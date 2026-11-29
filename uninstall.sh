#!/usr/bin/env bash
# Remove from the Ollama server:  sudo ./uninstall.sh   (Ollama itself is not touched)
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run with sudo: sudo ./uninstall.sh"; exit 1; }
rm -f /etc/systemd/system/ollama.service.d/10-gpu-guard.conf /etc/systemd/system/ollama-gpu-guard.service \
  /usr/local/bin/ollama-wait-gpu.sh /usr/local/bin/ollama-gpu-guard.sh /usr/local/bin/ollama-gpu-check
rmdir /etc/systemd/system/ollama.service.d 2>/dev/null || true
systemctl daemon-reload
echo "removed (settings kept in /etc/default/ollama-gpu-guard; delete it by hand if you want)."
