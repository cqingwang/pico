#!/usr/bin/env bash
# Build Pico binaries, freeze them under the target runtime root, and verify
# their identity. Never starts Pico and never changes the host ring.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ENV_FILE:-$ROOT/.env.pico}"
if [ -f "$ENV_FILE" ]; then
  # shellcheck disable=SC1090
  source "$ENV_FILE"
fi

build_id="${PICO_BUILD_ID:-pico-$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || date +%Y%m%d%H%M%S)}"
runtime="${RUNTIME_ASSETS:-/opt/runtime_assets/pico}"
build_root="$runtime/builds/$build_id"
mkdir -p "$build_root/bin" "$runtime/logs"

export VISION_IMAGE="${VISION_IMAGE:-dsgx10-vision:v2}"
vision_args=()
if [ "${ENABLE_VISION:-0}" = "1" ]; then
  vision_args+=(--with-vision)
fi

cd "$ROOT"
./build.sh "${vision_args[@]}"

src="$ROOT/ds41f-4xgx10-switchless"
for pair in \
  "$src/engine/build/server/dsgb10_rank:dsgb10_rank" \
  "$src/frontend/target/release/dsfront:dsfront"; do
  source="${pair%%:*}"
  name="${pair##*:}"
  [ -x "$source" ] || { echo "missing build output: $source" >&2; exit 1; }
  install -m 0755 "$source" "$build_root/bin/$name"
done

front_sha="$(sha256sum "$build_root/bin/dsfront" | awk '{print $1}')"
bin_sha="$(sha256sum "$build_root/bin/dsgb10_rank" | awk '{print $1}')"
python3 - "$build_root/manifest.json" "$build_id" "$ROOT" "$bin_sha" "$front_sha" <<'PY'
import json, subprocess, sys
path, build_id, root, bin_sha, front_sha = sys.argv[1:]
try:
    head = subprocess.check_output(["git", "-C", root, "rev-parse", "HEAD"], text=True).strip()
except subprocess.CalledProcessError:
    head = ""
json.dump({"build_id": build_id, "head": head, "dsgb10_rank_sha256": bin_sha, "dsfront_sha256": front_sha}, open(path, "w"), indent=2)
PY
manifest_sha="$(sha256sum "$build_root/manifest.json" | awk '{print $1}')"
printf 'PICO_BUILD_ID=%s\nPICO_BIN_SHA256=%s\nPICO_FRONT_SHA256=%s\nPICO_BUILD_MANIFEST_SHA256=%s\n' \
  "$build_id" "$bin_sha" "$front_sha" "$manifest_sha" > "$build_root/identity.env"
cat "$build_root/identity.env"
