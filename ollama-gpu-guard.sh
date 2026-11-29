#!/usr/bin/env bash
# Runs AFTER Ollama starts (its own oneshot unit, started with ollama.service). Checks that Ollama
# really puts models on the GPU; if it does not, restarts Ollama — at most MAX_RESTARTS times per
# boot, so a box whose GPU is really gone does not restart forever.
#
# The check is a real one: load a small model (PROBE_MODEL) and read /api/ps — the same
# size_vram / size that `ollama ps` shows as "100% GPU". Ollama's log wording changes between
# versions; this does not depend on it.
#
# Exit 0 = on the GPU (or nothing more to do); 1 = still on the CPU after the last restart.
set -u

CONF="${OLLAMA_GPU_GUARD_CONF:-/etc/default/ollama-gpu-guard}"
# shellcheck disable=SC1090
[ -r "$CONF" ] && . "$CONF"
OLLAMA_URL="${OLLAMA_URL:-http://127.0.0.1:11434}"
PROBE_MODEL="${PROBE_MODEL:-nomic-embed-text:latest}"
MAX_RESTARTS="${MAX_RESTARTS:-3}"
MIN_GPU_PERCENT="${MIN_GPU_PERCENT:-90}"
API_WAIT_SECONDS="${API_WAIT_SECONDS:-120}"
STATE_DIR="${STATE_DIR:-/run/ollama-gpu-guard}"
SLEEP="${SLEEP_SECONDS:-2}"
SYSTEMCTL="${SYSTEMCTL:-systemctl}"

log() { echo "ollama-gpu-guard: $*"; }

wait_api() {
  local waited=0
  until curl -fsS -m 5 "$OLLAMA_URL/api/version" >/dev/null 2>&1; do
    [ "$waited" -ge "$API_WAIT_SECONDS" ] && return 1
    sleep "$SLEEP"
    waited=$((waited + SLEEP))
  done
}

# Load the probe model, then print the share of it in GPU memory (0-100), or "" if unknown.
gpu_percent() {
  curl -fsS -m 300 "$OLLAMA_URL/api/embed" -H 'content-type: application/json' \
    -d "{\"model\":\"$PROBE_MODEL\",\"input\":\"gpu check\",\"keep_alive\":\"30s\"}" >/dev/null 2>&1 \
    || curl -fsS -m 300 "$OLLAMA_URL/api/generate" -H 'content-type: application/json' \
      -d "{\"model\":\"$PROBE_MODEL\",\"prompt\":\"hi\",\"stream\":false,\"keep_alive\":\"30s\",\"options\":{\"num_predict\":1}}" >/dev/null 2>&1 \
    || return 0
  curl -fsS -m 10 "$OLLAMA_URL/api/ps" 2>/dev/null | python3 -c '
import json, sys
want = sys.argv[1]
for m in json.load(sys.stdin).get("models", []):
    if m.get("name") == want or m.get("model") == want:
        size = m.get("size") or 0
        print(int(round(100 * (m.get("size_vram") or 0) / size)) if size else 0)
        break
' "$PROBE_MODEL" 2>/dev/null
}

unload_probe() {
  curl -fsS -m 30 "$OLLAMA_URL/api/embed" -H 'content-type: application/json' \
    -d "{\"model\":\"$PROBE_MODEL\",\"input\":\"\",\"keep_alive\":0}" >/dev/null 2>&1 || true
}

mkdir -p "$STATE_DIR" 2>/dev/null || true
count_file="$STATE_DIR/restarts"
restarts="$(cat "$count_file" 2>/dev/null || echo 0)"

if ! wait_api; then
  log "Ollama's API did not answer at $OLLAMA_URL within ${API_WAIT_SECONDS}s; nothing checked"
  exit 0
fi

pct="$(gpu_percent)"
unload_probe
if [ -z "$pct" ]; then
  log "could not load $PROBE_MODEL to check (is it installed? set PROBE_MODEL in $CONF); nothing changed"
  exit 0
fi

if [ "$pct" -ge "$MIN_GPU_PERCENT" ]; then
  log "OK: $PROBE_MODEL is ${pct}% on the GPU"
  echo 0 > "$count_file" 2>/dev/null || true
  exit 0
fi

if [ "$restarts" -ge "$MAX_RESTARTS" ]; then
  log "STILL ON THE CPU (${pct}% GPU) after $restarts restart(s); giving up until next boot. Check: nvidia-smi; journalctl -u ollama -b"
  exit 1
fi

restarts=$((restarts + 1))
echo "$restarts" > "$count_file" 2>/dev/null || true
log "Ollama is on the CPU (${pct}% GPU); restarting it ($restarts of $MAX_RESTARTS)"
# --no-block: this unit is started BY ollama.service; waiting here for its restart would deadlock.
"$SYSTEMCTL" --no-block restart ollama.service
exit 0
