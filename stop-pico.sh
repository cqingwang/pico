#!/usr/bin/env bash
# Stop Pico only. Never touch the shared host ring or another target.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ENV_FILE:-$ROOT/.env.pico}"
[ -f "$ENV_FILE" ] && { # shellcheck disable=SC1090
  source "$ENV_FILE"
}

if [ -f "$ROOT/ds41f-4xgx10-switchless/engine/server/service.sh" ]; then
  SERVICE_DIR="${SERVICE_DIR:-${RUNTIME_ASSETS:-/opt/runtime_assets/pico}/service}"
  FLEET="${PICO_STATE_DIR:-${RUNTIME_ASSETS:-/opt/runtime_assets/pico}/state}/fleet.conf"
  if [ -f "$FLEET" ]; then
    (
      cd "$ROOT/ds41f-4xgx10-switchless"
      FLEET="$FLEET" SERVICE_DIR="$SERVICE_DIR" DSGB10_HOME="$SERVICE_DIR" \
        engine/server/service.sh stop
    ) || true
  fi
fi

# The supervisor is a detached `service.sh _supervise` process, not a process
# named dsgb10_rank/dsfront. Stop it by its own pid so an old/invalid fleet
# cannot leave it restarting the front-end and holding the API port.
SUPERVISOR_PID_FILE="${SERVICE_DIR:-${RUNTIME_ASSETS:-/opt/runtime_assets/pico}/service}/run/supervisor.pid"
if [ -s "$SUPERVISOR_PID_FILE" ]; then
  supervisor_pid="$(cat "$SUPERVISOR_PID_FILE" 2>/dev/null || true)"
  if [ -n "$supervisor_pid" ] && kill -0 "$supervisor_pid" 2>/dev/null; then
    kill -TERM "$supervisor_pid" 2>/dev/null || true
    for _ in $(seq 1 120); do
      kill -0 "$supervisor_pid" 2>/dev/null || break
      sleep 0.5
    done
    if kill -0 "$supervisor_pid" 2>/dev/null; then
      echo "Pico supervisor $supervisor_pid did not stop after SIGTERM" >&2
      kill -KILL "$supervisor_pid" 2>/dev/null || true
    fi
  fi
fi

# The service supervisor normally reaps these. Keep an exact-process fallback
# so a failed service stop cannot leave Pico owning the fabric.
for name in dsfront dsgb10_rank; do
  pids="$(pgrep -x "$name" 2>/dev/null || true)"
  if [ -n "$pids" ]; then
    pkill -x "$name" 2>/dev/null || true
    for _ in $(seq 1 20); do
      pgrep -x "$name" >/dev/null 2>&1 || break
      sleep 0.5
    done
    pgrep -x "$name" >/dev/null 2>&1 && pkill -9 -x "$name" 2>/dev/null || true
  fi
done

if command -v docker >/dev/null 2>&1 \
   && docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx dsgx10-vision; then
  docker rm -f dsgx10-vision >/dev/null 2>&1 || true
  echo "Stopped dsgx10-vision sidecar"
fi
echo "Pico processes stopped; shared ring owner and christop untouched"
