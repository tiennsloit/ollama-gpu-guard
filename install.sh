#!/usr/bin/env bash
# Install on the Ollama server:  sudo ./install.sh
set -euo pipefail
cd "$(dirname "$0")"
[ "$(id -u)" -eq 0 ] || { echo "run with sudo: sudo ./install.sh"; exit 1; }
systemctl cat ollama.service >/dev/null 2>&1 || { echo "no ollama.service on this machine"; exit 1; }

install -m 0755 ollama-wait-gpu.sh /usr/local/bin/ollama-wait-gpu.sh
install -m 0755 ollama-gpu-guard.sh /usr/local/bin/ollama-gpu-guard.sh
install -m 0755 ollama-gpu-check.sh /usr/local/bin/ollama-gpu-check
install -d /etc/systemd/system/ollama.service.d
install -m 0644 10-gpu-guard.conf /etc/systemd/system/ollama.service.d/10-gpu-guard.conf
install -m 0644 ollama-gpu-guard.service /etc/systemd/system/ollama-gpu-guard.service

# How many GPUs to wait for: the number that answers NOW (run this while Ollama is on the GPU).
if [ ! -e /etc/default/ollama-gpu-guard ]; then
  n="$(nvidia-smi -L 2>/dev/null | grep -c '^GPU ' || true)"
  [ "${n:-0}" -ge 1 ] || n=1
  probe="nomic-embed-text:latest"
  if ! curl -fsS -m 5 http://127.0.0.1:11434/api/tags 2>/dev/null | grep -q "\"$probe\""; then
    echo "note: $probe is not installed; run 'ollama pull $probe' or set PROBE_MODEL in /etc/default/ollama-gpu-guard"
  fi
  cat > /etc/default/ollama-gpu-guard <<CONF
# ollama-gpu-guard settings
EXPECT_GPUS=$n          # wait for this many GPUs before Ollama starts
WAIT_SECONDS=180        # ...but never longer than this
PROBE_MODEL=$probe      # small model loaded to check where models run
MIN_GPU_PERCENT=90      # below this share in GPU memory = "on the CPU"
MAX_RESTARTS=3          # restarts per boot before giving up
CONF
  echo "wrote /etc/default/ollama-gpu-guard (EXPECT_GPUS=$n)"
fi

systemctl daemon-reload
echo "installed. Next boot: Ollama waits for the GPUs, then is checked (and restarted if on the CPU)."
echo "check now:   ollama-gpu-check"
echo "test it now: sudo systemctl restart ollama && sleep 20 && journalctl -u ollama -u ollama-gpu-guard -b | grep -E 'wait-gpu|gpu-guard'"
