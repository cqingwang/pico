#!/usr/bin/env bash
# Prepare Pico-owned assets without mutating the shared christop checkpoint.
#
# The source checkpoint is read-only. Unmodified safetensors shards may be
# hardlinked into the Pico checkpoint view; every index/metadata file is a
# private copy or generated file published with an atomic replace.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PARENT_ROOT="$(cd "$ROOT/.." && pwd)"
SRC="$ROOT/ds41f-4xgx10-switchless"
PYTHON_BIN="${PYTHON_BIN:-python3}"
CONFIG_FILE="${CONFIG_FILE:-$PARENT_ROOT/config.yaml}"
VARIANT="${MODEL_VARIANT:-official}"
TARGET="pico"
CHECKPOINT="${CHECKPOINT_DIR:-/opt/models/deepseek-ai/DeepSeek-V4.1-Flash-1017-heretic}"
ASSET_ROOT="${PICO_ASSET_ROOT:-/opt/models/pico/DeepSeek-V4.1-Flash-1017-heretic}"
RUNTIME_ASSETS="${RUNTIME_ASSETS:-/opt/runtime_assets/pico}"
ENGRAM_ROOT="$RUNTIME_ASSETS/engram"
OVERLAY_DIR=""
OVERLAY_SHA256="88324ceaa2c0754a2bdb4ef6bb388a088438e352358343e6c2c882009cdde864"
OVERLAY_SIZE="1091589280"
PLAN=0
SKIP_DISTRIBUTE=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --plan) PLAN=1; shift ;;
    --skip-distribute) SKIP_DISTRIBUTE=1; shift ;;
    --variant) VARIANT="${2:?missing --variant value}"; shift 2 ;;
    --target) TARGET="${2:?missing --target value}"; shift 2 ;;
    --checkpoint) CHECKPOINT="${2:?missing --checkpoint value}"; shift 2 ;;
    --asset-root) ASSET_ROOT="${2:?missing --asset-root value}"; shift 2 ;;
    --engram-root) ENGRAM_ROOT="${2:?missing --engram-root value}"; shift 2 ;;
    --overlay-dir) OVERLAY_DIR="${2:?missing --overlay-dir value}"; shift 2 ;;
    --overlay-sha256) OVERLAY_SHA256="${2:?missing --overlay-sha256 value}"; shift 2 ;;
    --overlay-size) OVERLAY_SIZE="${2:?missing --overlay-size value}"; shift 2 ;;
    *) echo "Usage: $0 [--plan] [--skip-distribute] [--variant official|abliterated] [--target pico] [--checkpoint DIR] [--asset-root DIR] [--engram-root DIR] [--overlay-dir DIR] [--overlay-sha256 SHA256] [--overlay-size BYTES]" >&2; exit 2 ;;
  esac
done

die() { echo "prepare-pico-assets: $*" >&2; exit 1; }
sha256_of() { sha256sum "$1" | awk '{print $1}'; }

[ "$TARGET" = "pico" ] || die "target must be pico"
case "$VARIANT" in official|abliterated) ;; *) die "unsupported variant: $VARIANT" ;; esac
[ -f "$CHECKPOINT/model.safetensors.index.json" ] \
  || die "missing source checkpoint index: $CHECKPOINT"
[[ "$OVERLAY_SIZE" =~ ^[0-9]+$ ]] || die "--overlay-size must be bytes"
[ -n "$OVERLAY_DIR" ] || OVERLAY_DIR="$ASSET_ROOT/overlay"

echo "variant=$VARIANT"
echo "source=$CHECKPOINT"
echo "asset_root=$ASSET_ROOT"
echo "checkpoint_view=$ASSET_ROOT/checkpoint-view"
echo "engram_root=$ENGRAM_ROOT"
echo "overlay_dir=$OVERLAY_DIR"

if [ "$VARIANT" = "abliterated" ]; then
  overlay="$OVERLAY_DIR/wo_b_l10_35_1017.safetensors"
  [ -f "$overlay" ] || die "abliterated overlay is missing: $overlay"
  actual_size="$(stat -c %s "$overlay")"
  [ "$actual_size" = "$OVERLAY_SIZE" ] \
    || die "overlay size $actual_size != $OVERLAY_SIZE: $overlay"
  actual_sha="$(sha256_of "$overlay")"
  [ "$actual_sha" = "$OVERLAY_SHA256" ] \
    || die "overlay SHA-256 $actual_sha != $OVERLAY_SHA256: $overlay"
fi

if [ "$PLAN" -eq 1 ]; then
  "$PYTHON_BIN" - "$CHECKPOINT/model.safetensors.index.json" "$VARIANT" <<'PY'
import json
import sys

path, variant = sys.argv[1], sys.argv[2]
index = json.load(open(path, encoding="utf-8"))
weight_map = index["weight_map"]
print(f"source_shards={len(set(weight_map.values()))}")
if variant == "abliterated":
    changed = 0
    for key in weight_map:
        parts = key.split(".")
        if (
            len(parts) >= 4
            and parts[0] == "layers"
            and parts[2] == "attn"
            and parts[3] == "wo_b"
        ):
            if 10 <= int(parts[1]) <= 35:
                changed += 1
    print(f"wo_b_redirects={changed}")
PY
  exit 0
fi

DSW_CONVERT="$SRC/engine/build/weights/dsw_convert"
DSW_VERIFY="$SRC/engine/build/weights/dsw_verify"
ENGRAM_PACK="$SRC/engine/build/engram/engram_pack"
ENGRAM_ROWCHECK="$SRC/engine/build/engram/engram_rowcheck"
for tool in "$DSW_CONVERT" "$DSW_VERIFY" "$ENGRAM_PACK"; do
  [ -x "$tool" ] || die "missing build tool: $tool (run deploy.sh build --target=pico)"
done

mkdir -p "$ASSET_ROOT/weights" "$ASSET_ROOT/engram-src" \
  "$ENGRAM_ROOT" "$RUNTIME_ASSETS/state" \
  "$RUNTIME_ASSETS/assets" "$RUNTIME_ASSETS/logs"

export PICO_OVERLAY_DIR="$OVERLAY_DIR"
"$PYTHON_BIN" "$ROOT/checkpoint_view.py" \
  --source "$CHECKPOINT" \
  --view "$ASSET_ROOT/checkpoint-view" \
  --variant "$VARIANT" \
  --overlay-dir "$OVERLAY_DIR" \
  --expected-overlay-sha256 "$OVERLAY_SHA256" \
  --expected-overlay-size "$OVERLAY_SIZE"

for r in 0 1 2 3; do
  out="$ASSET_ROOT/weights/rank${r}.dsw"
  if [ -f "$out" ] && "$DSW_VERIFY" --file "$out" --crc-only; then
    echo "rank${r}.dsw: existing file passed CRC verification"
    continue
  fi
  if [ -f "$out" ]; then
    bad="$out.invalid.$(date +%Y%m%dT%H%M%SZ)"
    mv -f "$out" "$bad"
    echo "rank${r}.dsw: moved invalid prior output to $bad" >&2
  fi
  temporary="$ASSET_ROOT/weights/.rank${r}.dsw.staging.$$"
  rm -f "$temporary"
  trap 'rm -f "$temporary"' EXIT
  "$DSW_CONVERT" --ckpt "$ASSET_ROOT/checkpoint-view" --rank "$r" \
    --out "$temporary" --threads 4 --mem-gib 8
  "$DSW_VERIFY" --file "$temporary" --crc-only
  mv -f "$temporary" "$out"
  trap - EXIT
done

engram_src="$ASSET_ROOT/engram-src"
for r in 0 1 2 3; do
  l1="$engram_src/engram-l1-r${r}of4.bin"
  l14="$engram_src/engram-l14-r${r}of4.bin"
  if [ -f "$l1" ] && [ -f "$l14" ]; then
    if [ -x "$ENGRAM_ROWCHECK" ]; then
      "$ENGRAM_ROWCHECK" "$l1" "$CHECKPOINT" 1000
      "$ENGRAM_ROWCHECK" "$l14" "$CHECKPOINT" 1000
    fi
    continue
  fi
  temporary_dir="$ASSET_ROOT/.engram-rank${r}.staging.$$"
  rm -rf "$temporary_dir"
  mkdir -p "$temporary_dir"
  trap 'rm -rf "$temporary_dir"' EXIT
  "$ENGRAM_PACK" "$CHECKPOINT" "$temporary_dir" "$r"
  if [ -x "$ENGRAM_ROWCHECK" ]; then
    "$ENGRAM_ROWCHECK" "$temporary_dir/engram-l1-r${r}of4.bin" "$CHECKPOINT" 1000
    "$ENGRAM_ROWCHECK" "$temporary_dir/engram-l14-r${r}of4.bin" "$CHECKPOINT" 1000
  fi
  mv -f "$temporary_dir/engram-l1-r${r}of4.bin" "$l1"
  mv -f "$temporary_dir/engram-l14-r${r}of4.bin" "$l14"
  rmdir "$temporary_dir"
  trap - EXIT
done

hashmap="$engram_src/engram_hashmap.bin"
if [ ! -f "$hashmap" ]; then
  temporary="$engram_src/.engram_hashmap.bin.staging.$$"
  rm -f "$temporary"
  trap 'rm -f "$temporary"' EXIT
  "$PYTHON_BIN" "$SRC/engine/engram/py/make_hashmap_stdlib.py" \
    "$CHECKPOINT" "$temporary"
  mv -f "$temporary" "$hashmap"
  trap - EXIT
fi

for r in 0 1 2 3; do
  ln -sfn "$engram_src/engram-l1-r${r}of4.bin" "$ENGRAM_ROOT/engram-l1-r${r}of4.bin"
  ln -sfn "$engram_src/engram-l14-r${r}of4.bin" "$ENGRAM_ROOT/engram-l14-r${r}of4.bin"
done
ln -sfn "$hashmap" "$ENGRAM_ROOT/engram_hashmap.bin"

install -m 0644 "$ROOT/cfmlp_wave12.bin" "$RUNTIME_ASSETS/assets/cfmlp_wave12.bin"
install -m 0644 "$SRC/tools/stack4/cfmlp_cml.bin" "$RUNTIME_ASSETS/assets/cfmlp_cml.bin"
install -m 0644 "$ASSET_ROOT/checkpoint-view/LINKS.tsv" "$ASSET_ROOT/LINKS.tsv"

"$PYTHON_BIN" - "$ASSET_ROOT" <<'PY'
import hashlib
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
lines = []
for path in sorted(p for p in root.rglob("*") if p.is_file()):
    relative = path.relative_to(root)
    if relative.as_posix() == "MANIFEST.sha256" or relative.name.startswith(".MANIFEST.sha256."):
        continue
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(8 << 20), b""):
            digest.update(chunk)
    lines.append(f"{digest.hexdigest()}  {relative}")
temporary = root / ".MANIFEST.sha256.staging"
with temporary.open("w", encoding="utf-8", newline="\n") as stream:
    stream.write("\n".join(lines) + "\n")
    stream.flush()
    import os
    os.fsync(stream.fileno())
os.replace(temporary, root / "MANIFEST.sha256")
print(f"manifest: {len(lines)} files")
PY

if [ "$SKIP_DISTRIBUTE" -eq 1 ]; then
  echo "asset preparation complete; worker distribution explicitly skipped"
  exit 0
fi

echo "distributing rank-specific assets over the physical ring control path"
"$ROOT/distribute-pico-assets.sh" \
  --asset-root "$ASSET_ROOT" \
  --runtime-assets "$RUNTIME_ASSETS" \
  --engram-root "$ENGRAM_ROOT"
echo "asset preparation and distribution complete"
