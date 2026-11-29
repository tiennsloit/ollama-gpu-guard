#!/usr/bin/env bash
# Tests with fake nvidia-smi / curl / systemctl. Run: ./test/run.sh
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"

# fake nvidia-smi: prints $GPUS lines, but only from call number $GPU_AFTER on
cat > "$T/bin/nvidia-smi" <<'S'
#!/usr/bin/env bash
c=$(( $(cat "$FAKE/smi_calls" 2>/dev/null || echo 0) + 1 )); echo $c > "$FAKE/smi_calls"
[ "$c" -ge "${GPU_AFTER:-1}" ] || exit 9
for i in $(seq 0 $(( ${GPUS:-2} - 1 ))); do echo "GPU $i: Quadro M6000 24GB (UUID: x)"; done
S
# fake curl: /api/version ok unless API_DOWN; /api/embed fails if NO_MODEL; /api/ps -> $PS_JSON
cat > "$T/bin/curl" <<'S'
#!/usr/bin/env bash
url=""; for a in "$@"; do case "$a" in http*) url="$a";; esac; done
echo "$url" >> "$FAKE/curl_log"
case "$url" in
  */api/version) [ -z "${API_DOWN:-}" ] && echo '{"version":"0.40.19"}' || exit 7 ;;
  */api/embed|*/api/generate) [ -z "${NO_MODEL:-}" ] || exit 22; echo '{}' ;;
  */api/ps) if [ -n "${PS_JSON:-}" ]; then echo "$PS_JSON"; else echo '{"models":[]}'; fi ;;
esac
S
cat > "$T/bin/systemctl" <<'S'
#!/usr/bin/env bash
echo "$*" >> "$FAKE/systemctl_log"
S
cat > "$T/bin/sleep" <<'S'
#!/usr/bin/env bash
exit 0
S
chmod +x "$T/bin/"*

reset() { rm -rf "$T/f"; mkdir -p "$T/f/state"; : > "$T/f/dev"; }
run() { # run <script> [VAR=val...]
  local s="$1"; shift
  env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T" FAKE="$T/f" OLLAMA_GPU_GUARD_CONF=/nonexistent \
    STATE_DIR="$T/f/state" NVIDIA_DEV="$T/f/dev" "$@" bash "$HERE/$s" 2>&1
}
check() { # check <name> <condition...>
  local name="$1"; shift
  if "$@"; then pass=$((pass+1)); echo "ok   $name"; else fail=$((fail+1)); echo "FAIL $name"; echo "     out: $out"; fi
}
has() { grep -q -- "$1" <<<"$out"; }
restarted() { grep -q "restart ollama.service" "$T/f/systemctl_log" 2>/dev/null; }
ps_pct() { echo "{\"models\":[{\"name\":\"nomic-embed-text:latest\",\"size\":1000,\"size_vram\":$1}]}"; }

# --- wait-gpu
reset; out="$(run ollama-wait-gpu.sh EXPECT_GPUS=2)"; rc=$?
check "wait: GPUs already up -> starts at once" [ $rc -eq 0 ]; check "wait: says ready after 0s" has "2 GPU(s) ready after 0s"
reset; out="$(run ollama-wait-gpu.sh EXPECT_GPUS=2 GPU_AFTER=4)"; rc=$?
check "wait: GPUs late -> waits, then starts" has "ready after 6s"
reset; out="$(run ollama-wait-gpu.sh EXPECT_GPUS=2 GPUS=1 WAIT_SECONDS=10)"; rc=$?
check "wait: only 1 of 2 GPUs -> gives up after the limit, still exit 0" [ $rc -eq 0 ]; check "wait: says so" has "only 1 of 2 GPU(s) after 10s"
reset; rm "$T/f/dev"; out="$(run ollama-wait-gpu.sh EXPECT_GPUS=1 WAIT_SECONDS=4)"
check "wait: no /dev/nvidiactl yet -> not ready" has "after 4s; starting Ollama anyway"

# --- guard
reset; out="$(run ollama-gpu-guard.sh PS_JSON="$(ps_pct 1000)")"; rc=$?
check "guard: 100% GPU -> OK" has "OK: nomic-embed-text:latest is 100% on the GPU"; check "guard: no restart when on GPU" bash -c "! grep -q restart '$T/f/systemctl_log' 2>/dev/null"
reset; out="$(run ollama-gpu-guard.sh PS_JSON="$(ps_pct 0)" SYSTEMCTL="$T/bin/systemctl")"; rc=$?
check "guard: 0% GPU -> restarts Ollama" restarted; check "guard: restart uses --no-block" grep -q -- "--no-block restart" "$T/f/systemctl_log"
check "guard: counts the restart" [ "$(cat "$T/f/state/restarts")" = 1 ]
reset; echo 3 > "$T/f/state/restarts"; out="$(run ollama-gpu-guard.sh PS_JSON="$(ps_pct 0)" SYSTEMCTL="$T/bin/systemctl")"; rc=$?
check "guard: after MAX_RESTARTS -> gives up, exit 1" [ $rc -eq 1 ]; check "guard: no 4th restart" bash -c "! grep -q restart '$T/f/systemctl_log' 2>/dev/null"
reset; echo 2 > "$T/f/state/restarts"; out="$(run ollama-gpu-guard.sh PS_JSON="$(ps_pct 1000)")"
check "guard: success resets the count" [ "$(cat "$T/f/state/restarts")" = 0 ]
reset; out="$(run ollama-gpu-guard.sh PS_JSON="$(ps_pct 500)" SYSTEMCTL="$T/bin/systemctl")"
check "guard: half on GPU (50%) counts as CPU -> restart" restarted
reset; out="$(run ollama-gpu-guard.sh NO_MODEL=1 SYSTEMCTL="$T/bin/systemctl")"; rc=$?
check "guard: probe model missing -> says so, no restart" has "could not load nomic-embed-text"; check "guard: missing model exit 0" [ $rc -eq 0 ]
check "guard: missing model never restarts" bash -c "! grep -q restart '$T/f/systemctl_log' 2>/dev/null"
reset; out="$(run ollama-gpu-guard.sh API_DOWN=1 API_WAIT_SECONDS=4 SYSTEMCTL="$T/bin/systemctl")"; rc=$?
check "guard: API never answers -> no restart, exit 0" [ $rc -eq 0 ]; check "guard: says the API did not answer" has "did not answer"

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
