#!/usr/bin/env bash
# Distribute rank-specific Pico assets over the physical-ring control path.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PARENT_ROOT="$(cd "$ROOT/.." && pwd)"
PYTHON_BIN="${PYTHON_BIN:-python3}"
CONFIG_FILE="${CONFIG_FILE:-$PARENT_ROOT/config.yaml}"
ASSET_ROOT="${PICO_ASSET_ROOT:-/opt/models/pico/DeepSeek-V4.1-Flash-1017-heretic}"
RUNTIME_ASSETS="${RUNTIME_ASSETS:-/opt/runtime_assets/pico}"
ENGRAM_ROOT="$RUNTIME_ASSETS/engram"

die() { echo "distribute-pico-assets: $*" >&2; exit 1; }
sha256_of() { sha256sum "$1" | awk '{print $1}'; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --asset-root) ASSET_ROOT="${2:?missing --asset-root value}"; shift 2 ;;
    --runtime-assets) RUNTIME_ASSETS="${2:?missing --runtime-assets value}"; ENGRAM_ROOT="$RUNTIME_ASSETS/engram"; shift 2 ;;
    --engram-root) ENGRAM_ROOT="${2:?missing --engram-root value}"; shift 2 ;;
    *) die "usage: $0 [--asset-root DIR] [--runtime-assets DIR] [--engram-root DIR]" ;;
  esac
done

[ -f "$ASSET_ROOT/MANIFEST.sha256" ] || die "asset manifest is missing under $ASSET_ROOT"
for rank in 0 1 2 3; do
  [ -s "$ASSET_ROOT/weights/rank${rank}.dsw" ] || die "rank${rank}.dsw is missing"
  [ -s "$ASSET_ROOT/engram-src/engram-l1-r${rank}of4.bin" ] || die "rank${rank} Engram L1 is missing"
  [ -s "$ASSET_ROOT/engram-src/engram-l14-r${rank}of4.bin" ] || die "rank${rank} Engram L14 is missing"
done
[ -s "$ASSET_ROOT/engram-src/engram_hashmap.bin" ] || die "Engram hashmap is missing"
[ -s "$RUNTIME_ASSETS/assets/cfmlp_wave12.bin" ] || die "cfmlp_wave12.bin is missing"
[ -s "$RUNTIME_ASSETS/assets/cfmlp_cml.bin" ] || die "cfmlp_cml.bin is missing"

worker_rows=()
while IFS=$'\t' read -r rank ssh_target proxy; do
  [ -n "$rank" ] || continue
  worker_rows+=("${rank}|${ssh_target}|${proxy}")
done < <("$PYTHON_BIN" - "$PARENT_ROOT/program.py" "$CONFIG_FILE" <<'PY'
import json
import subprocess
import sys
from collections import deque

program, config = sys.argv[1:]
result = subprocess.run(
    [sys.executable, program, "ring-topology", "--config", config, "--json"],
    check=True,
    capture_output=True,
    text=True,
)
document = json.loads(result.stdout)
nodes = document["nodes"]
order = [
    name
    for name, _rank in sorted(
        ((name, int(record["rank"])) for name, record in nodes.items()),
        key=lambda item: item[1],
    )
]
head = order[0]
user = nodes[head]["ssh"].split("@", 1)[0]
adjacency = {name: [] for name in nodes}
for name, record in nodes.items():
    for domain in (0, 1):
        adjacency[name].append(
            (record[f"fabric_neighbor{domain}"], record[f"fabric_neighbor_ip{domain}"])
        )

for rank, worker in enumerate(order[1:], start=1):
    queue = deque([head])
    parent = {head: None}
    edge_ip = {}
    while queue:
        current = queue.popleft()
        for neighbor, ip in adjacency[current]:
            if neighbor in parent:
                continue
            parent[neighbor] = current
            edge_ip[neighbor] = ip
            queue.append(neighbor)
    if worker not in parent:
        raise SystemExit(f"no fabric path from {head} to {worker}")
    path = []
    current = worker
    while current is not None:
        path.append(current)
        current = parent[current]
    path.reverse()
    hops = [f"{user}@{edge_ip[node]}" for node in path[1:-1]]
    print(f"{rank}\t{user}@{edge_ip[worker]}\t{','.join(hops)}")
PY
)

[ "${#worker_rows[@]}" -eq 3 ] \
  || die "physical topology produced ${#worker_rows[@]} worker rows, expected 3"

for row in "${worker_rows[@]}"; do
  IFS='|' read -r rank ssh_target proxy <<< "$row"
  ssh_base=(ssh -n -o BatchMode=yes -o ConnectTimeout=10)
  [ -z "$proxy" ] || ssh_base+=(-o "ProxyJump=$proxy")
  # rsync uses this SSH process's stdin for its protocol; never pass -n here.
  # Standalone verification SSH commands above still use -n so they cannot
  # consume the topology/loop input.
  ssh_command="ssh -o BatchMode=yes -o ConnectTimeout=10"
  [ -z "$proxy" ] || ssh_command+=" -o ProxyJump=$proxy"
  "${ssh_base[@]}" "$ssh_target" \
    "mkdir -p '$ASSET_ROOT/weights' '$ENGRAM_ROOT' '$RUNTIME_ASSETS/assets'"

  sync_file() {
    local source="$1" destination="$2" digest remote_digest
    digest="$(sha256_of "$source")"
    remote_digest="$("${ssh_base[@]}" "$ssh_target" \
      "sha256sum '$destination' 2>/dev/null" | awk '{print $1}' || true)"
    if [ "$remote_digest" = "$digest" ]; then
      echo "$destination: already verified"
      return 0
    fi
    rsync -a --checksum --partial --inplace --no-times -e "$ssh_command" \
      "$source" "$ssh_target:$destination" </dev/null
    "${ssh_base[@]}" "$ssh_target" \
      "printf '%s  %s\\n' '$digest' '$destination' | sha256sum -c -"
  }

  sync_file "$ASSET_ROOT/weights/rank${rank}.dsw" \
    "$ASSET_ROOT/weights/rank${rank}.dsw"
  sync_file "$ASSET_ROOT/engram-src/engram-l1-r${rank}of4.bin" \
    "$ENGRAM_ROOT/engram-l1-r${rank}of4.bin"
  sync_file "$ASSET_ROOT/engram-src/engram-l14-r${rank}of4.bin" \
    "$ENGRAM_ROOT/engram-l14-r${rank}of4.bin"
  sync_file "$ASSET_ROOT/engram-src/engram_hashmap.bin" \
    "$ENGRAM_ROOT/engram_hashmap.bin"
  sync_file "$RUNTIME_ASSETS/assets/cfmlp_wave12.bin" \
    "$RUNTIME_ASSETS/assets/cfmlp_wave12.bin"
  sync_file "$RUNTIME_ASSETS/assets/cfmlp_cml.bin" \
    "$RUNTIME_ASSETS/assets/cfmlp_cml.bin"

  "${ssh_base[@]}" "$ssh_target" \
    "test -s '$ASSET_ROOT/weights/rank${rank}.dsw' && test -s '$ENGRAM_ROOT/engram-l1-r${rank}of4.bin' && test -s '$ENGRAM_ROOT/engram-l14-r${rank}of4.bin' && test -s '$ENGRAM_ROOT/engram_hashmap.bin' && test -s '$RUNTIME_ASSETS/assets/cfmlp_wave12.bin' && test -s '$RUNTIME_ASSETS/assets/cfmlp_cml.bin'" \
    || die "rank ${rank} asset set is incomplete on ${ssh_target}"
  echo "rank ${rank} assets verified on ${ssh_target}"
done

echo "Pico worker asset distribution complete"
