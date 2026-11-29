#!/usr/bin/env bash
# Runs BEFORE Ollama starts (ExecStartPre). At boot the NVIDIA driver can come up a few seconds
# after ollama.service; Ollama then finds no GPU and runs every model on the CPU until it is
# restarted. This waits until the GPUs answer, so Ollama sees them the first time.
#
# Never blocks Ollama for good: after WAIT_SECONDS it lets Ollama start anyway (the guard then
# restarts it once the GPUs are up).
set -u

CONF="${OLLAMA_GPU_GUARD_CONF:-/etc/default/ollama-gpu-guard}"
# shellcheck disable=SC1090
[ -r "$CONF" ] && . "$CONF"
WAIT_SECONDS="${WAIT_SECONDS:-180}"
EXPECT_GPUS="${EXPECT_GPUS:-1}"
STEP="${STEP_SECONDS:-2}"
NVIDIA_DEV="${NVIDIA_DEV:-/dev/nvidiactl}"

log() { echo "ollama-wait-gpu: $*"; }

gpu_count() {
  command -v nvidia-smi >/dev/null 2>&1 || { echo 0; return; }
  nvidia-smi -L 2>/dev/null | grep -c '^GPU '
}

waited=0
while :; do
  n="$(gpu_count)"
  if [ "${n:-0}" -ge "$EXPECT_GPUS" ] && [ -e "$NVIDIA_DEV" ]; then
    log "$n GPU(s) ready after ${waited}s"
    exit 0
  fi
  if [ "$waited" -ge "$WAIT_SECONDS" ]; then
    log "only ${n:-0} of $EXPECT_GPUS GPU(s) after ${WAIT_SECONDS}s; starting Ollama anyway"
    exit 0
  fi
  sleep "$STEP"
  waited=$((waited + STEP))
done
