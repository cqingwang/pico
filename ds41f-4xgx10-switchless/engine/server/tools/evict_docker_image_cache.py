#!/usr/bin/env python3
"""Drop the clean page cache of a Docker image's overlay layers.

The Pico engine's evict_cache.py covers model and runtime files, but not the
image layers under /var/lib/docker/overlay2. That matters on GB10: CUDA
allocates from free pages, not from reclaimable page cache. The 24.4 GB
PyTorch vision image can therefore leave a rank looking as if a model were
still resident.

The image is only read here. posix_fadvise(DONTNEED) drops clean cached pages
and leaves every file and layer intact. The Docker root is normally readable
only by root, so this script re-runs itself through sudo -n when needed.

  python3 evict_docker_image_cache.py IMAGE
"""

from __future__ import annotations

import json
import os
import stat
import subprocess
import sys


MIN_FILE_BYTES = 1 << 20


def mem_free_gib() -> float:
    with open("/proc/meminfo", encoding="ascii") as f:
        for line in f:
            if line.startswith("MemFree:"):
                return int(line.split()[1]) / 2**20
    raise RuntimeError("/proc/meminfo has no MemFree")


def image_layer_roots(image: str) -> list[str]:
    result = subprocess.run(
        ["docker", "image", "inspect", "--format", "{{json .GraphDriver.Data}}", image],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or f"docker image inspect failed for {image}")
    try:
        data = json.loads(result.stdout)
    except json.JSONDecodeError as exc:
        raise RuntimeError(f"docker returned invalid overlay metadata for {image}") from exc
    roots = [p for p in str(data.get("LowerDir", "")).split(":") if p]
    if not roots:
        raise RuntimeError(f"{image} has no overlay LowerDir entries")
    return roots


def evict(roots: list[str]) -> int:
    seen: set[tuple[int, int]] = set()
    count = 0
    for root in roots:
        for directory, _, files in os.walk(root, followlinks=False):
            for name in files:
                path = os.path.join(directory, name)
                try:
                    info = os.stat(path, follow_symlinks=False)
                except OSError:
                    continue
                if not stat.S_ISREG(info.st_mode) or info.st_size < MIN_FILE_BYTES:
                    continue
                key = (info.st_dev, info.st_ino)
                if key in seen:
                    continue
                seen.add(key)
                try:
                    fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
                except OSError:
                    continue
                try:
                    os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
                    count += 1
                finally:
                    os.close(fd)
    return count


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(f"usage: {argv[0]} IMAGE", file=sys.stderr)
        return 2
    image = argv[1]
    try:
        roots = image_layer_roots(image)
    except RuntimeError as exc:
        print(f"evict-docker-image-cache: {exc}", file=sys.stderr)
        return 1

    if os.geteuid() != 0:
        command = [
            "sudo",
            "-n",
            sys.executable,
            os.path.realpath(__file__),
            image,
        ]
        try:
            return subprocess.run(command, check=False).returncode
        except OSError as exc:
            print(
                "evict-docker-image-cache: cannot inspect Docker layer cache without "
                f"passwordless sudo: {exc}",
                file=sys.stderr,
            )
            return 1

    before = mem_free_gib()
    os.sync()
    files = evict(roots)
    print(
        f"{image}: MemFree {before:.1f} -> {mem_free_gib():.1f} GiB after dropping "
        f"Docker layer page cache ({len(roots)} layers, {files} files)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
