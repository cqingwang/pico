#!/usr/bin/env python3
"""Create a Pico checkpoint view without ever writing through a source inode.

Only immutable ``.safetensors`` shards may be hardlinked. Index and metadata
files are always private copies/generated files published with ``os.replace``.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import stat
import tempfile
from pathlib import Path

METADATA_NAMES = {
    "config.json",
    "generation_config.json",
    "model.safetensors.index.json",
    "tokenizer.json",
    "tokenizer_config.json",
    "special_tokens_map.json",
    "chat_template.jinja",
}


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(8 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _write_replace(path: Path, data: bytes, mode: int = 0o644) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, raw = tempfile.mkstemp(prefix=f".{path.name}.", dir=str(path.parent))
    temporary = Path(raw)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, mode)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def prepare_checkpoint_index(source: Path, destination: Path, variant: str) -> int:
    """Copy a canonical index or render the abliterated overlay index.

    ``destination`` may already be a hardlink to the source. It is deliberately
    not opened for writing: the replacement breaks that link before publishing.
    """
    if variant not in {"official", "abliterated"}:
        raise SystemExit(f"unsupported variant: {variant}")
    source_data = source.read_bytes()
    document = json.loads(source_data)
    if variant == "official":
        data = source_data
        redirects = 0
    else:
        weight_map = document.get("weight_map")
        if not isinstance(weight_map, dict):
            raise SystemExit(f"checkpoint index lacks weight_map: {source}")
        redirects = 0
        for key, filename in list(weight_map.items()):
            parts = str(key).split(".")
            if (
                len(parts) >= 4
                and parts[0] == "layers"
                and parts[2] == "attn"
                and parts[3] == "wo_b"
            ):
                try:
                    layer = int(parts[1])
                except ValueError as exc:
                    raise SystemExit(f"invalid layer in checkpoint index: {key}") from exc
                if 10 <= layer <= 35:
                    weight_map[key] = "wo_b_l10_35_1017.safetensors"
                    redirects += 1
        if redirects != 52:
            raise SystemExit(f"expected 52 wo_b redirects, got {redirects}")
        data = json.dumps(document, indent=2, ensure_ascii=False).encode() + b"\n"
    if destination.exists():
        try:
            same = destination.samefile(source)
        except OSError:
            same = False
        if not same and destination.read_bytes() == data:
            return redirects
    _write_replace(destination, data)
    return redirects


def _snapshot(directory: Path) -> dict[str, tuple[int, int, int, int, int, str]]:
    snapshot: dict[str, tuple[int, int, int, int, int, str]] = {}
    for path in sorted(directory.iterdir()):
        if not path.is_file() or path.is_symlink():
            continue
        info = path.stat()
        snapshot[path.name] = (
            info.st_dev,
            info.st_ino,
            info.st_size,
            info.st_mtime_ns,
            stat.S_IMODE(info.st_mode),
            _sha256(path) if not path.name.endswith(".safetensors") else "",
        )
    return snapshot


def _validate_overlay(
    overlay_source: Path,
    expected_sha256: str | None,
    expected_size: int | None,
) -> tuple[int, int, int, int, str]:
    if not overlay_source.is_file():
        raise SystemExit(f"abliterated overlay is missing: {overlay_source}")
    info = overlay_source.stat()
    if expected_size is not None and info.st_size != expected_size:
        raise SystemExit(
            f"abliterated overlay size {info.st_size} != expected {expected_size}: "
            f"{overlay_source}"
        )
    digest = _sha256(overlay_source)
    if expected_sha256 is not None and digest != expected_sha256:
        raise SystemExit(
            f"abliterated overlay SHA-256 {digest} != expected {expected_sha256}: "
            f"{overlay_source}"
        )
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, digest


def build_view(
    source: Path,
    view: Path,
    variant: str,
    *,
    overlay_dir: Path | None = None,
    expected_overlay_sha256: str | None = None,
    expected_overlay_size: int | None = None,
) -> int:
    source = source.resolve()
    view = view.resolve()
    if not source.is_dir():
        raise SystemExit(f"source checkpoint is missing: {source}")
    if source == view or view in source.parents or source in view.parents:
        raise SystemExit(f"checkpoint view must not be inside the source: {view}")
    index = source / "model.safetensors.index.json"
    if not index.is_file():
        raise SystemExit(f"source index is missing: {index}")

    if overlay_dir is None:
        configured = os.environ.get("PICO_OVERLAY_DIR", "")
        overlay_dir = (
            Path(configured)
            if configured
            else source.parent / f"{source.name}-overlay"
        )
    overlay_dir = overlay_dir.resolve()
    overlay_source = overlay_dir / "wo_b_l10_35_1017.safetensors"
    overlay_identity = None
    if variant == "abliterated":
        overlay_identity = _validate_overlay(
            overlay_source, expected_overlay_sha256, expected_overlay_size
        )

    before = _snapshot(source)
    device = source.stat().st_dev
    if view.parent.exists() and view.parent.stat().st_dev != device:
        raise SystemExit(
            f"checkpoint view must share the source checkpoint filesystem: "
            f"{view.parent} is not on device {device}"
        )
    view.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{view.name}.staging.", dir=str(view.parent)))
    if staging.stat().st_dev != device:
        shutil.rmtree(staging, ignore_errors=True)
        raise SystemExit(f"staging filesystem differs from source checkpoint: {staging}")
    try:
        for path in sorted(source.iterdir()):
            if not path.is_file() or path.is_symlink():
                continue
            target = staging / path.name
            if path.name.endswith(".safetensors") and path.name != "wo_b_l10_35_1017.safetensors":
                try:
                    os.link(path, target)
                except OSError as exc:
                    raise SystemExit(
                        f"hardlink failed for {path} -> {target}; source and asset root "
                        f"must share a filesystem: {exc}"
                    ) from exc
            else:
                # Metadata must never be hardlinked, because later index
                # regeneration would otherwise mutate the original checkpoint.
                target.write_bytes(path.read_bytes())
                os.chmod(target, stat.S_IMODE(path.stat().st_mode))

        overlay_target = staging / "wo_b_l10_35_1017.safetensors"
        if variant == "abliterated":
            os.link(overlay_source.resolve(), overlay_target)

        redirects = prepare_checkpoint_index(
            index, staging / "model.safetensors.index.json", variant
        )
        for path in sorted(staging.iterdir()):
            if not path.is_file():
                continue
            if path.name.endswith(".safetensors") and path.name != "wo_b_l10_35_1017.safetensors":
                source_path = source / path.name
                if path.stat().st_ino != source_path.stat().st_ino:
                    raise SystemExit(f"weight shard was not hardlinked: {path}")
            elif path.name != "wo_b_l10_35_1017.safetensors":
                source_path = source / path.name
                if source_path.exists() and path.stat().st_ino == source_path.stat().st_ino:
                    raise SystemExit(f"metadata still shares the source inode: {path}")
        if variant == "abliterated" and not os.path.samefile(overlay_source, overlay_target):
            raise SystemExit(f"overlay was not hardlinked from the verified source: {overlay_target}")

        lines = ["src\tdst\tmode\tdev\tinode\tsha256"]
        for path in sorted(staging.iterdir(), key=lambda item: item.name):
            if not path.is_file():
                continue
            source_path = source / path.name
            if path.name.endswith(".safetensors"):
                mode = "hardlink"
                src_text = str(
                    overlay_source
                    if path.name == "wo_b_l10_35_1017.safetensors"
                    else source_path
                )
                sha = ""
            else:
                mode = "copy"
                src_text = str(source_path)
                sha = _sha256(path)
            info = path.stat()
            lines.append(
                f"{src_text}\t{view / path.name}\t{mode}\t"
                f"{info.st_dev}\t{info.st_ino}\t{sha}"
            )
        _write_replace(staging / "LINKS.tsv", ("\n".join(lines) + "\n").encode())

        after = _snapshot(source)
        if before != after:
            raise SystemExit("source checkpoint changed during view generation")
        if overlay_identity is not None:
            after_overlay = (
                overlay_source.stat().st_dev,
                overlay_source.stat().st_ino,
                overlay_source.stat().st_size,
                overlay_source.stat().st_mtime_ns,
                _sha256(overlay_source),
            )
            if after_overlay != overlay_identity:
                raise SystemExit("abliterated overlay changed during view generation")

        if view.exists():
            old = Path(tempfile.mkdtemp(prefix=f".{view.name}.old.", dir=str(view.parent)))
            try:
                os.replace(view, old / "view")
                try:
                    os.replace(staging, view)
                except BaseException:
                    os.replace(old / "view", view)
                    raise
            finally:
                shutil.rmtree(old, ignore_errors=True)
        else:
            os.replace(staging, view)
        print(f"{view}: variant={variant} redirects={redirects}")
        return 0
    finally:
        shutil.rmtree(staging, ignore_errors=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--view", type=Path, required=True)
    parser.add_argument("--variant", choices=("official", "abliterated"), required=True)
    parser.add_argument(
        "--overlay-dir",
        type=Path,
        help="directory containing wo_b_l10_35_1017.safetensors "
        "(default: $PICO_OVERLAY_DIR or <source>-overlay)",
    )
    parser.add_argument("--expected-overlay-sha256", default=None)
    parser.add_argument("--expected-overlay-size", type=int, default=None)
    args = parser.parse_args()
    return build_view(
        args.source,
        args.view,
        args.variant,
        overlay_dir=args.overlay_dir,
        expected_overlay_sha256=args.expected_overlay_sha256,
        expected_overlay_size=args.expected_overlay_size,
    )


if __name__ == "__main__":
    raise SystemExit(main())
