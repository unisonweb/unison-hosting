# Shared by the scripts in this directory. Sourced, not run.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSH_PORT=4122
# The server: $UNISON_HOST if set (e.g. a test droplet), else the production
# reserved IP. It survives rebuilding the droplet; if it ever changes, update
# it here (it is `tofu -chdir=terraform output -raw ip`).
PROD_HOST=134.199.138.57
host() { echo "${UNISON_HOST:-$PROD_HOST}"; }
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
