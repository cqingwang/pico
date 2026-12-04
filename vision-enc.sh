#!/bin/bash
# Optional image & video encoder sidecar beside Pico v2. Text serving does not require this.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="${ENV_FILE:-$ROOT/.env}"
if [ -f "$ENV_FILE" ]; then
  # shellcheck disable=SC1090
  source "$ENV_FILE"
fi

DATA_DIR="${DATA_DIR:-$HOME/dsgb10}"
MODEL_VARIANT="${MODEL_VARIANT:-official}"
VISION_PORT="${VISION_PORT:-18950}"
VISION_IMAGE="${VISION_IMAGE:-dsgx10-vision:v2}"

VISION_MODEL_DIR="${VISION_MODEL_DIR:-}"
if [ -z "$VISION_MODEL_DIR" ]; then
  VISION_MODEL_DIR="$DATA_DIR/ckpt-official"
  if [ "$MODEL_VARIANT" = "abliterated" ] && [ -d "$DATA_DIR/ckpt-ablit" ]; then
    VISION_MODEL_DIR="$DATA_DIR/ckpt-ablit"
  fi
fi
[ -f "$VISION_MODEL_DIR/inference/vision.py" ] \
  || { echo "vision model is missing inference/vision.py: $VISION_MODEL_DIR" >&2; exit 1; }

if docker ps --format '{{.Names}}' | grep -qx dsgx10-vision; then
  echo "dsgx10-vision already running"
  exit 0
fi

docker rm -f dsgx10-vision >/dev/null 2>&1 || true
docker run -d --name dsgx10-vision --restart unless-stopped --gpus all --net=host --memory=6g \
  -e VISION_PRELOAD=1 \
  -v "$VISION_MODEL_DIR:/model:ro" \
  -v "$HOME/.cache/huggingface:/root/.cache/huggingface:ro" \
  -v "$ROOT/ds41f-4xgx10-switchless/tools/vision:/app:ro" \
  --entrypoint python3 \
  "$VISION_IMAGE" \
  /app/vision_encoder.py --host 127.0.0.1 --port "$VISION_PORT" --model /model

for _ in $(seq 1 90); do
  if docker logs dsgx10-vision 2>&1 | grep -q "loaded "; then
    docker logs dsgx10-vision 2>&1 | grep "loaded "
    echo "dsgx10-vision ready on 127.0.0.1:$VISION_PORT"
    exit 0
  fi
  if ! docker ps --format '{{.Names}}' | grep -qx dsgx10-vision; then
    docker logs dsgx10-vision 2>&1 | tail -n 40
    exit 1
  fi
  sleep 2
done
docker logs dsgx10-vision 2>&1 | tail -n 80
echo "Timed out waiting for dsgx10-vision"
exit 1
