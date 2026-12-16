# Shared by the scripts in this directory. Sourced, not run.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSH_PORT=4122
# The server: $UNISON_HOST if set (e.g. a staging droplet), else Terraform's output.
host() {
  if [[ -n "${UNISON_HOST:-}" ]]; then echo "$UNISON_HOST"; return; fi
  tofu -chdir="$ROOT/terraform" output -raw ip
}
ssh_() { ssh -o BatchMode=yes -p "$SSH_PORT" "unison@$(host)" "$@"; }
# Run a command with NOMAD_ADDR / CONSUL_HTTP_ADDR pointing at the server
# through a short-lived ssh tunnel.
with_tunnel() {
  local h; h=$(host)
  ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -p "$SSH_PORT" -f -N \
    -L 14646:127.0.0.1:4646 -L 18500:127.0.0.1:8500 "unison@$h"
  local pid rc=0; pid=$(pgrep -n -f "[s]sh .*-L 14646:127.0.0.1:4646 .*unison@$h" || true)
  NOMAD_ADDR=http://127.0.0.1:14646 CONSUL_HTTP_ADDR=127.0.0.1:18500 NOMAD_TOKEN= "$@" || rc=$?
  [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  return "$rc"
}
