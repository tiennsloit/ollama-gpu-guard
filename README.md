# ollama-gpu-guard

Makes Ollama on a Linux NVIDIA GPU server (Ubuntu, systemd) use the **GPU after every boot**,
without a manual `sudo systemctl restart ollama`.

**Why it happens:** at boot, `ollama.service` can start a few seconds before the NVIDIA driver is
ready. Ollama finds no GPU, runs everything on the CPU, and stays that way until restarted.

## What it does

1. **Before Ollama starts** (`ollama-wait-gpu.sh`, an `ExecStartPre`): waits until `nvidia-smi`
   lists the expected number of GPUs (at most 180 s, then starts Ollama anyway).
2. **After Ollama starts** (`ollama-gpu-guard.sh`, its own oneshot unit): loads a small model
   (`nomic-embed-text`) and reads `/api/ps` — the same figure `ollama ps` shows as "100% GPU".
   Under 90% on the GPU → restarts Ollama. At most 3 restarts per boot, so a box whose GPU is
   really broken does not restart forever.

It never changes Ollama's own settings, models or `ollama.service` itself (only a drop-in file).

## Install (on the server)

On the server:

```sh
git clone https://github.com/tiennsloit/ollama-gpu-guard.git
cd ollama-gpu-guard && sudo ./install.sh
```

Needs: systemd, `ollama.service` (the official installer makes it), `nvidia-smi`, `curl`, `python3`,
and a small model to probe with (`ollama pull nomic-embed-text`, or set `PROBE_MODEL`).

Run it **while Ollama is on the GPU**: the installer counts the GPUs that answer now and waits for
that many at boot. Settings: `/etc/default/ollama-gpu-guard`.

## Check

```sh
ollama-gpu-check                       # GPUs, ollama ps, what the guard did this boot
sudo systemctl restart ollama          # try it without rebooting; then ollama-gpu-check
```

Log lines start with `ollama-wait-gpu:` and `ollama-gpu-guard:` (`journalctl -b -u ollama -u ollama-gpu-guard`).

## Remove

```sh
sudo ~/ollama-gpu-guard/uninstall.sh
```

## Files

| File | Installed as |
|---|---|
| `ollama-wait-gpu.sh` | `/usr/local/bin/ollama-wait-gpu.sh` |
| `ollama-gpu-guard.sh` | `/usr/local/bin/ollama-gpu-guard.sh` |
| `ollama-gpu-check.sh` | `/usr/local/bin/ollama-gpu-check` |
| `10-gpu-guard.conf` | `/etc/systemd/system/ollama.service.d/10-gpu-guard.conf` |
| `ollama-gpu-guard.service` | `/etc/systemd/system/ollama-gpu-guard.service` |

## Tests

`./test/run.sh`: both scripts against fake `nvidia-smi`, `curl` and `systemctl` (20 checks: GPU late,
GPU missing, CPU fallback, restart limit, missing probe model, API down). Runs on macOS or Linux.
