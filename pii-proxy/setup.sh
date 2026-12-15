#!/usr/bin/env bash
# One entry point for the whole PII chain: Presidio, the fork, and the gate.
#
#   ./pii-proxy/setup.sh check     preflight: env vars, Presidio, fork, gate host
#   ./pii-proxy/setup.sh presidio  deploy the 2 Presidio containers on LXC 109
#   ./pii-proxy/setup.sh fork      open the GPU window: stop the voice LLM, start the fork
#   ./pii-proxy/setup.sh gate      deploy the gate on the host named by POC_SSH/POC_IP
#   ./pii-proxy/setup.sh all       check, then presidio, fork, gate, and a final verify
#   ./pii-proxy/setup.sh bench     run the 24-case bench (the fork must be open)
#   ./pii-proxy/setup.sh close     close the GPU window and give the GPU back
#   ./pii-proxy/setup.sh status    show what runs now, on all 3 hosts
#
# The gate host is free to choose. The PoC guest (LXC 110) was removed on
# 2026-12-15. Set POC_SSH, POC_IP and POC_DIR in .env to the new host. LXC 109
# is a strong candidate: the Presidio analyzer and the litellm-router already
# run there, so the gate calls both over localhost. The fork stays on legion-t5
# either way, because it needs the GPU.
#
# Every step delegates to the existing scripts and reads the same .env.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts-lib.sh
source ./scripts-lib.sh
load_env

# The vars the full chain needs. check reports them; the deploy steps need them.
CHAIN_VARS="LITELLM_SSH LITELLM_HOST_IP LEGION_SSH LEGION_IP HOMELAB_PEPPE_SUDO_PASSWORD POC_SSH POC_IP POC_DIR PRESIDIO_ANALYZER_URL DECISION_FORK_URL LITELLM_URL"

report_env() {
  local missing=0 name
  echo "--- env vars ---"
  for name in $CHAIN_VARS; do
    if [ -z "${!name:-}" ]; then
      echo "MISS $name  (add it to .env, see .env.example)"
      missing=1
    else
      echo "ok    $name"
    fi
  done
  return $missing
}

probe() { # probe <name> <base-url> <health-path>
  if curl -fsS --max-time 8 "$2$3" >/dev/null 2>&1; then
    echo "ok    $1  $2"
  else
    echo "FAIL  $1  $2  (is it deployed and running?)"
  fi
}

cmd_check() {
  local bad=0
  report_env || bad=1
  echo "--- services ---"
  probe "presidio analyzer" "$PRESIDIO_ANALYZER_URL" /health || true
  probe "decision fork" "$DECISION_FORK_URL" /health || true
  if [ -n "${POC_SSH:-}" ]; then
    if ssh -n -o ConnectTimeout=8 "$POC_SSH" 'docker info >/dev/null 2>&1'; then
      echo "ok    gate host docker  $POC_SSH"
    else
      echo "FAIL  gate host docker  $POC_SSH  (set POC_SSH/POC_IP to the new gate host)"
      bad=1
    fi
  fi
  if [ "$bad" = 0 ]; then
    echo "preflight done. Run: ./pii-proxy/setup.sh all"
  else
    echo "preflight has failures. Fix them, then run check again." >&2
  fi
  return $bad
}

cmd_presidio() { ./pii-proxy/deploy-presidio.sh; }
cmd_fork()     { ./pii-proxy/gpu-window.sh open; }
cmd_gate()     { ./pii-proxy/deploy-gate.sh; }

cmd_all() {
  # Missing env vars block everything. Service health does not: the steps
  # below start the services they need.
  if ! report_env; then
    echo "add the missing vars to .env first" >&2
    exit 1
  fi
  echo "=== step 1/4: Presidio ==="
  cmd_presidio
  echo "=== step 2/4: fork (GPU window open) ==="
  cmd_fork
  echo "=== step 3/4: gate ==="
  cmd_gate
  echo "=== step 4/4: verify ==="
  probe "presidio analyzer" "$PRESIDIO_ANALYZER_URL" /health
  probe "decision fork" "$DECISION_FORK_URL" /health
  probe "gate" "http://${POC_IP}:8086" /healthz
  echo "chain deployed. Gate log page: http://${POC_IP}:8086/log"
}

cmd_bench() {
  if ! curl -fsS --max-time 8 "${DECISION_FORK_URL}/health" >/dev/null 2>&1; then
    echo "the fork does not answer. Open the GPU window first: ./pii-proxy/setup.sh fork" >&2
    exit 1
  fi
  python3 pii-proxy/pii_bench.py
}

cmd_close() { ./pii-proxy/gpu-window.sh close; }

cmd_status() {
  echo "=== GPU window ==="
  ./pii-proxy/gpu-window.sh state || true
  echo "=== Presidio ==="
  ./pii-proxy/deploy-presidio.sh check || true
  echo "=== gate ==="
  ./pii-proxy/deploy-gate.sh check || true
}

case "${1:-check}" in
  check)    cmd_check ;;
  presidio) cmd_presidio ;;
  fork)     cmd_fork ;;
  gate)     cmd_gate ;;
  all)      cmd_all ;;
  bench)    cmd_bench ;;
  close)    cmd_close ;;
  status)   cmd_status ;;
  *) echo "use check, presidio, fork, gate, all, bench, close or status" >&2; exit 1 ;;
esac