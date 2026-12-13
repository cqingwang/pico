#!/bin/bash
# Launch Pico v2 (spark-max) on 4x NVIDIA DGX Spark.
# Reads .env (copied from .env.example) and fleet.conf (copied from fleet.conf.example).
#
# Usage:
#   ./start.sh                    # Uses PROFILE from .env (default: max-speed)
#   PROFILE=lossless ./start.sh   # Override to strictly lossless mode
#   PICO_EXTRA="--setenv ..." ./start.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC="$ROOT/ds41f-4xgx10-switchless"

if [ -n "${ENV_FILE:-}" ] && [ -f "$ENV_FILE" ]; then
  # shellcheck disable=SC1090
  source "$ENV_FILE"
elif [ -f "$ROOT/.env" ]; then
  source "$ROOT/.env"
fi

PROFILE="${PROFILE:-max-speed}"
MODEL_VARIANT="${MODEL_VARIANT:-official}"
MODEL_NAME="${MODEL_NAME:-DeepSeek-V4.1-Flash-1017-heretic}"
LISTEN_ADDR="${LISTEN_ADDR:-127.0.0.1 0.0.0.0}"
LISTEN_PORT="${LISTEN_PORT:-8888}"
API_KEY_FILE="${API_KEY_FILE:-$HOME/api-key}"
DATA_DIR="${DATA_DIR:-$HOME/dsgb10}"
CHECKPOINT_DIR="${CHECKPOINT_DIR:-$DATA_DIR/ckpt-heretic}"
PICO_ASSET_ROOT="${PICO_ASSET_ROOT:-$DATA_DIR/ckpt-heretic}"
PICO_WEIGHTS_DIR="${PICO_WEIGHTS_DIR:-$PICO_ASSET_ROOT/weights}"
PICO_ENGRAM_DIR="${PICO_ENGRAM_DIR:-${RUNTIME_ENGRAM_DIR:-$DATA_DIR/engram}}"
PICO_DEFAULT_THINKING="${PICO_DEFAULT_THINKING:-0}"
DSGB10_MAX_TOKENS="${DSGB10_MAX_TOKENS:-}"
DSGB10_EFFORT="${DSGB10_EFFORT:-}"
export SERVICE_DIR="${SERVICE_DIR:-$DATA_DIR/service}"
export BIN_DIR="${BIN_DIR:-$PICO_WEIGHTS_DIR/../bin}"
export LOG_DIR="${LOG_DIR:-$DATA_DIR/logs}"
export RING_LOCK="${RING_LOCK:-$DATA_DIR/ring.lock}"
FLEET_CONF="${FLEET_CONF:-$ROOT/fleet.conf}"
USE_HAIRPIN="${USE_HAIRPIN:-1}"
DRAFT_WEIGHTS_TEMPLATE="${DRAFT_WEIGHTS_TEMPLATE:-${PICO_DRAFTER_TEMPLATE:-}}"
CF_MLP_FILE="${CF_MLP_FILE:-$ROOT/cfmlp_wave12.bin}"
CF_MLP_LOSSLESS_FILE="${CF_MLP_LOSSLESS_FILE:-$HOME/cfmlp_cml.bin}"
LOOP_ADAPTER_DIR="${LOOP_ADAPTER_DIR:-$DATA_DIR/adapters/r5a/checkpoints/r5a-000300}"
MAX_CTX="${MAX_CTX:-1048576}"
PICO_SESSION_STORE_GIB="${PICO_SESSION_STORE_GIB:-12}"
SLOTS="${SLOTS:-126}"
BIG_SLOTS="${BIG_SLOTS:-1}"
WIDE_ROWS="${WIDE_ROWS:-640}"
ENABLE_VISION="${ENABLE_VISION:-0}"
VISION_PORT="${VISION_PORT:-18950}"
VISION_IMAGE="${VISION_IMAGE:-dsgx10-vision:v2}"
VISION_MODEL_DIR="${VISION_MODEL_DIR:-$CHECKPOINT_DIR}"

TOKENIZER="$CHECKPOINT_DIR/tokenizer.json"
if [ "$MODEL_VARIANT" = "abliterated" ] && [ -f "$PICO_ASSET_ROOT/checkpoint-view/tokenizer.json" ]; then
  TOKENIZER="$PICO_ASSET_ROOT/checkpoint-view/tokenizer.json"
fi

export FLEET="$FLEET_CONF"
test -f "$FLEET" || { echo "ERROR: Missing $FLEET (copy fleet.conf.example -> fleet.conf)"; exit 1; }
ENGINE_BIN="${DSGB10_BIN:-$SRC/engine/build/server/dsgb10_rank}"
FRONT_BIN="${DSGB10_FRONT_BIN:-$SRC/frontend/target/release/dsfront}"
test -x "$ENGINE_BIN" || { echo "ERROR: Missing dsgb10_rank at $ENGINE_BIN (run ./build.sh)"; exit 1; }
test -x "$FRONT_BIN" || { echo "ERROR: Missing dsfront at $FRONT_BIN (run ./build.sh)"; exit 1; }
export DSGB10_BIN="$ENGINE_BIN"
export DSGB10_FRONT_BIN="$FRONT_BIN"
test -f "$PICO_WEIGHTS_DIR/rank0.dsw" || { echo "ERROR: Missing rank0.dsw in $PICO_WEIGHTS_DIR"; exit 1; }
test -f "$PICO_ENGRAM_DIR/engram_hashmap.bin" || { echo "ERROR: Missing engram_hashmap.bin in $PICO_ENGRAM_DIR"; exit 1; }
test -f "$TOKENIZER" || { echo "ERROR: Missing tokenizer at $TOKENIZER"; exit 1; }
test -s "$API_KEY_FILE" || { echo "ERROR: Missing API key at $API_KEY_FILE"; exit 1; }

# Common lossless core flags
ARGS=(
  "--max-ctx" "$MAX_CTX" "--session-gib" "$PICO_SESSION_STORE_GIB"
  "--slots" "$SLOTS" "--big-slots" "$BIG_SLOTS"
  "--setenv" "DSGB10_BUDGET=1" "--setenv" "DSGB10_DRAFT1=6" "--setenv" "DSGB10_WIDE=$WIDE_ROWS"
  "--setenv" "DSGB10_BATCH_PREFILL=1024,4" "--setenv" "DSGB10_BATCH_PREFILL_WAIT_MS=6,5,35"
  "--draft-head4" "--draft-markov8" "--setenv" "DSGB10_HEAD4_C1=1"
  "--setenv" "DSGB10_CF_ALPHA=1.0" "--setenv" "DSGB10_CERT=2" "--setenv" "DSGB10_WIDE_MOE_BM=auto"
  "--setenv" "DSGB10_WIDE_SH=1" "--setenv" "DSGB10_WIDE_AR=2"
  "--setenv" "DSGB10_PF_TUNE=${PICO_PF_TUNE:-hc,small,down}"
  "--setenv" "DSGB10_PF_DP=1" "--setenv" "DSGB10_PF_SH=1"
  "--setenv" "DSGB10_PF_RSB=16,8,8"
  "--setenv" "DSGB10_DRAFT_MAX=7"
  "--setenv" "DSGB10_REUSE_EXACT=1" "--setenv" "DSGB10_HEADG=2" "--setenv" "DSGB10_HEAD_GEMM=1"
  "--setenv" "DSGB10_WIDE_PIPE=4" "--setenv" "DSGB10_WIDE_ATTN_PIPE=2" "--setenv" "DSGB10_WIDE_PIPE_BLOCKS=12"
  "--setenv" "DSGB10_WIDE_PIPE_MIN=32" "--setenv" "DSGB10_WIDE_ATTN_PIPE_MIN=32"
  "--setenv" "DSGB10_GSAMPLE=1" "--setenv" "DSGB10_GCOUPLE=0.8"
  "--setenv" "DSGB10_GCOUPLE_CF=0.835,-0.044" "--setenv" "DSGB10_CF_TAIL=0.355,0.473"
  "--setenv" "DSGB10_GATE_SEP=1"
  "--setenv" "DSGB10_DRAFT_FP4=79"
  "--setenv" "DSGB10_COPY=1" "--setenv" "DSGB10_COPY_ROWS=64" "--setenv" "DSGB10_COPY_SHARED=0"
  "--setenv" "DSGB10_COPY_ENTER=16" "--setenv" "DSGB10_COPY_SW=1" "--setenv" "DSGB10_COPY_DELTA=1"
  "--setenv" "DSGB10_EXACT_SOLO=136" "--setenv" "DSGB10_NORM_EXACT=1" "--setenv" "DSGB10_WIDE_EXACT=95"
  "--setenv" "DSGB10_WIDE_EXACT_MT=2"
  "--setenv" "DSGB10_END_EARLY=1"
)

# Optional lossless external self-distilled drafter
if [ -n "$DRAFT_WEIGHTS_TEMPLATE" ]; then
  ARGS+=("--draft-weights" "$DRAFT_WEIGHTS_TEMPLATE")
fi

# Pico consumes christop's shared physical ring and its hardware hairpin.
# The host ring is owned by spark-ring-mesh.service; Pico never installs a
# target-specific profile.
[ "$USE_HAIRPIN" = "1" ] || {
  echo "ERROR: Pico uses christop's shared hardware hairpin ring; USE_HAIRPIN must be 1" >&2
  exit 1
}
ARGS+=("--setenv" "DSGB10_RING_DIRECT=3" "--setenv" "DSGB10_RING_RSBAL=1")

case "$PROFILE" in
  max-speed)
    test -f "$CF_MLP_FILE" || { echo "ERROR: Missing $CF_MLP_FILE"; exit 1; }
    ARGS+=(
      "--setenv" "DSGB10_CF_MLP=$CF_MLP_FILE"
      "--setenv" "DSGB10_WIDE_FP4=0"
      "--setenv" "DSGB10_WIDE_BF16RS=1"
      "--setenv" "DSGB10_WIDE_WOA_FP8=1"
      "--setenv" "DSGB10_WIDE_THRESH=0.12"
      "--setenv" "DSGB10_WIDE_COST=24,2.2,70,0.24"
      "--setenv" "DSGB10_L2PF=d:d0=30,da=25,db=35,dh=25/c2:plan=wqa+wqb+woa+wob+gate+sh13+sh2,u1=wob,u2=wob,u3=wob,u4=sh2,w1=60,w2=30,w3=15,w3i=30,w4=35"
      "--setenv" "DSGB10_PF_ATTN32=3"
      "--setenv" "DSGB10_PF_WOA_FP8=1"
      "--setenv" "DSGB10_PF_DENSE_FP4=12"
      "--setenv" "DSGB10_PF_MOE_FP4=1"
      "--setenv" "DSGB10_PF_MHC_PARTS=1"
      "--setenv" "DSGB10_PF_MHC_R=16"
      "--setenv" "DSGB10_PF_MOE_AT=10"
      "--setenv" "DSGB10_PF_MOE_AT_BF16=1"
      "--setenv" "DSGB10_PF_MOE_BF16RS=1"
      "--setenv" "DSGB10_DEC_FP4=15"
      "--setenv" "DSGB10_DEC_FP4_SKIP=2"
      "--setenv" "DSGB10_DEC_GATE=1"
      "--setenv" "DSGB10_DRAFT_DYN=2"
      "--spec-gate" "ratio"
      "--spec-row-ms" "15.39,18.55,21.76,24.63,27.67,30.54,33.44,36.33"
      "--setenv" "DSGB10_THINK_EXACT=3"
      "--setenv" "DSGB10_THINK_OEA=2,24"
      "--setenv" "DSGB10_THINK_EXACT_WIDE_MAXR=0"
      "--setenv" "DSGB10_OEA=2,24,9"
    )
    ;;
  lossless)
    test -f "$CF_MLP_LOSSLESS_FILE" || { echo "ERROR: Missing $CF_MLP_LOSSLESS_FILE"; exit 1; }
    ARGS+=(
      "--setenv" "DSGB10_CF_MLP=$CF_MLP_LOSSLESS_FILE"
      "--setenv" "DSGB10_WIDE_COST=24,2.2,57,1.1"
      "--setenv" "DSGB10_L2PF=d:d0=50,da=40,db=60,dh=35/c2:plan=wqa+wqb+woa+wob+gate+sh13+sh2,u1=wob,u2=wob,u3=wob,u4=sh2,w1=110,w2=50,w3=20,w3i=40,w4=60"
      "--setenv" "DSGB10_PF_ATTN32=1"
      "--setenv" "DSGB10_PF_MOE_AT=0"
      "--setenv" "DSGB10_DRAFT_DYN=5"
      "--setenv" "DSGB10_WIDE_BF16RS=0"
    )
    ;;
  *)
    echo "ERROR: Unknown PROFILE='$PROFILE' (expected: max-speed | lossless)"
    exit 2
    ;;
esac

if [ "$ENABLE_VISION" = "1" ]; then
  "$ROOT/vision-enc.sh"
  # Docker's PyTorch vision image is much larger than the visual model itself.
  # Its unused overlay layers otherwise retain clean page cache that GB10 CUDA
  # cannot reclaim, reducing Pico's free device memory and session store.
  python3 "$SRC/engine/server/tools/evict_docker_image_cache.py" "$VISION_IMAGE"
fi

FRONT_LOOP_ARGS=""
if [ -f "$LOOP_ADAPTER_DIR/loop.json" ]; then
  ARGS+=("--setenv" "DSGB10_LOOP_ADAPTER=$LOOP_ADAPTER_DIR")
  FRONT_LOOP_ARGS="--loop-alias"
fi

export DSGB10_PROD=1
export DSGB10_ADDR="$LISTEN_ADDR"
export DSGB10_PORT="$LISTEN_PORT"
export DSGB10_KEY_FILE="$API_KEY_FILE"
export ENABLE_VISION VISION_PORT VISION_IMAGE VISION_MODEL_DIR MODEL_VARIANT
export DATA_DIR CHECKPOINT_DIR PICO_ASSET_ROOT
export DSGB10_ENGINE_ARGS="${ARGS[*]} ${PICO_EXTRA:-}"
export DSGB10_FRONT_ARGS="--tokenizer $TOKENIZER --model-name $MODEL_NAME --encoding 1017 --prediction --max-image-rows-in-flight 40000 --top-p 1.0 --thinking-reserve 8192 --thinking-reserve-min 2048 $FRONT_LOOP_ARGS ${PICO_FRONT_EXTRA:-}"
[ -n "$DSGB10_MAX_TOKENS" ] && DSGB10_FRONT_ARGS+=" --max-tokens $DSGB10_MAX_TOKENS"
[ -n "$DSGB10_EFFORT" ] && DSGB10_FRONT_ARGS+=" --effort $DSGB10_EFFORT"
if [ "$PICO_DEFAULT_THINKING" = "1" ]; then DSGB10_FRONT_ARGS+=" --thinking"; else DSGB10_FRONT_ARGS+=" --no-thinking"; fi
[ "$ENABLE_VISION" = "1" ] && DSGB10_FRONT_ARGS="$DSGB10_FRONT_ARGS --vision-addr 127.0.0.1:$VISION_PORT"

echo "Starting Pico v2 (spark-max) | profile=$PROFILE | ring=shared-hairpin | port=$LISTEN_PORT"
cd "$SRC"
exec engine/server/service.sh start
