#!/usr/bin/env bash
# Free the GPU of legion-t5 for the test, and give it back at the end.
#
#   ./pii-proxy/gpu-window.sh open     stop the voice LLM, start the fork
#   ./pii-proxy/gpu-window.sh close    stop the fork, start the voice LLM again
#   ./pii-proxy/gpu-window.sh state    show what runs now
#
# The voice LLM of the Alpha 2 robot (container alpha2-voice-llm of alpha2-stack,
# rootless podman, port 11437) holds the GPU outside the window. LiteLLM sends `alpha2-voice` to
# qwen3.8-27b-nothink on gaming-b650 while it is stopped.
#
# Owner decision 2026-10-30: the embed and rerank tiers (system units llama-embed
# and llama-rerank) stay off and disabled. LiteLLM uses their gaming-b650 CPU
# tiers. `close` does not start them. If they run, `close` stops them again.
# Start them again only on an owner decision (see legion-t5 doc in alpha2-stack).
#
# The 2 tier units are system units, so a stop needs sudo. The script reads the
# password from ~/.env through scripts-lib.sh. It never writes it to a file, and
# it never puts it on a command line.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts-lib.sh
source ./scripts-lib.sh
load_env
need LEGION_SSH LEGION_IP HOMELAB_PEPPE_SUDO_PASSWORD

# It pipes the password into the standard input of sudo -S on the far side.
remote_sudo() {
  printf '%s\n' "$HOMELAB_PEPPE_SUDO_PASSWORD" |
    ssh "$LEGION_SSH" "sudo -S -p '' $*"
}

# The embed and rerank tiers stay off (owner decision 2026-10-30). Stop them if they run.
stop_tiers() {
  if ssh -n "$LEGION_SSH" 'systemctl is-active -q llama-embed || systemctl is-active -q llama-rerank'; then
    remote_sudo systemctl stop llama-embed llama-rerank
  fi
}

state() {
  ssh -n "$LEGION_SSH" 'echo "--- units ---"; systemctl is-active llama-embed llama-rerank; podman ps -a --filter name=alpha2-voice-llm --format "voice: {{.Names}} {{.Status}}"
echo "--- fork ---"; podman ps --filter name=decision-fork --format "{{.Names}} {{.Status}}"
echo "--- gpu ---"; nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader'
}

case "${1:-state}" in
  open)
    echo "step 1/3: stop the voice LLM (and the embed and rerank tiers, if they run)"
    ssh -n "$LEGION_SSH" 'podman stop alpha2-voice-llm 2>/dev/null || true'
    stop_tiers
    echo "step 2/3: start the fork on port 11436"
    ssh -n "$LEGION_SSH" 'podman start decision-fork'
    echo "step 3/3: wait for the health check"
    for i in $(seq 1 60); do
      if curl -fsS --max-time 5 "http://${LEGION_IP}:11436/health" >/dev/null 2>&1; then
        echo "fork ready on ${LEGION_IP}:11436"; state; exit 0
      fi
      sleep 5
    done
    echo "the fork did not answer in 300 seconds" >&2; state; exit 1 ;;
  close)
    echo "step 1/2: stop the fork (and the embed and rerank tiers, if they run)"
    ssh -n "$LEGION_SSH" 'podman stop decision-fork || true'
    stop_tiers
    echo "step 2/2: start the voice LLM again"
    ssh -n "$LEGION_SSH" 'podman start alpha2-voice-llm' || echo "warning: the voice LLM did not start" >&2
    state ;;
  state) state ;;
  *) echo "use open, close or state" >&2; exit 1 ;;
esac
