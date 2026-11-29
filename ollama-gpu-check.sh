#!/usr/bin/env bash
# ollama-gpu-check: where is Ollama running models right now, and what did the guard do this boot?
echo "== GPUs";        nvidia-smi --query-gpu=index,name,memory.used,memory.total --format=csv,noheader 2>&1
echo "== ollama ps";   ollama ps 2>&1
echo "== this boot";   journalctl -b -u ollama -u ollama-gpu-guard --no-pager 2>/dev/null | grep -E 'ollama-wait-gpu|ollama-gpu-guard' | tail -10
