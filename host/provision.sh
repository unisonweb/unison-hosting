#!/usr/bin/env bash
#
# Turns a stock Debian droplet into the Unison server, or brings an existing
# one up to date with this directory. Safe to re-run. Runs ON the server as
# root; use scripts/provision from a laptop, which copies this directory over
# and supplies the secrets below.
#
# Secrets arrive as files in $SECRETS_DIR (default /root/provision-secrets),
# are installed where they belong, and the directory is removed:
#   do-dns-token         DigitalOcean API token, DNS scope only (Caddy DNS-01)
#   docker-config.json   registry pull credentials (doctl registry docker-config --read-write=false)
#   backup.env           SPACES_HOST (e.g. sfo3.digitaloceanspaces.com), SPACES_BUCKET,
#                        SPACES_KEY, SPACES_SECRET -- a Spaces key for the backups bucket
#   pg_service.conf      libpq service file with a [users] entry: the database
#                        admin (doadmin) connection, for the monthly pg-dump
# Missing files are left as they were, so config-only re-runs need none.

set -euo pipefail
cd "$(dirname "$0")"

# Pinned on purpose: nothing here benefits from tracking releases. Bump
# deliberately, re-run, and check `scripts/bootstrap` still comes up green.
NOMAD_VERSION="2.0.4"
CONSUL_VERSION="2.0.2"
CONSUL_TEMPLATE_VERSION="0.42.1"
CADDY_VERSION="2.11.9"
# Caddy is built with two plugins: DigitalOcean DNS (for DNS-01 / wildcard
# certificates) and layer4 (the TLS proxy BYOC clusters connect to on 29183).
CADDY_PLUGINS="github.com/caddy-dns/digitalocean@v0.0.0-20250606074528-04bde2867106 github.com/mholt/caddy-l4@v0.1.3"

SECRETS_DIR="${SECRETS_DIR:-/root/provision-secrets}"
export DEBIAN_FRONTEND=noninteractive

log() { echo "== $*"; }

# --- packages -----------------------------------------------------------------
log "packages"
apt-get -qq update
apt-get -qq install -y ca-certificates curl gnupg jq unzip docker.io s3cmd rsync postgresql-client \
  unattended-upgrades apt-listchanges >/dev/null

# Security updates install themselves. No automatic reboots: a kernel update
# waits for someone to reboot at a quiet moment (docs/operations.md).
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

# HashiCorp binaries from releases.hashicorp.com, checksum-verified, rather
# than their apt repo: one less third-party repo to keep trusted for a decade.
hashi() {
  local name="$1" ver="$2" have
  have=$("/usr/bin/$name" -v 2>/dev/null | grep -o -E '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
  [[ "$have" == "$ver" ]] && return 0
  log "$name $ver (had: ${have:-none})"
  local base="https://releases.hashicorp.com/$name/$ver" zip="${name}_${ver}_linux_amd64.zip" tmp
  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/$zip" "$base/$zip"
  curl -fsSL -o "$tmp/SHA256SUMS" "$base/${name}_${ver}_SHA256SUMS"
  (cd "$tmp" && grep " $zip\$" SHA256SUMS | sha256sum -c --quiet)
  unzip -o -q "$tmp/$zip" -d "$tmp"
  install -m 0755 "$tmp/$name" "/usr/bin/$name"
  rm -rf "$tmp"
}
hashi nomad "$NOMAD_VERSION"
hashi consul "$CONSUL_VERSION"
hashi consul-template "$CONSUL_TEMPLATE_VERSION"
ln -sf /usr/bin/consul-template /usr/local/bin/consul-template

# --- caddy --------------------------------------------------------------------
want="v$CADDY_VERSION $CADDY_PLUGINS"
if [[ "$(cat /etc/caddy/BUILT_FROM 2>/dev/null || true)" != "$want" ]]; then
  log "building caddy $CADDY_VERSION with: $CADDY_PLUGINS"
  systemctl start docker
  with=""; for p in $CADDY_PLUGINS; do with+=" --with $p"; done
  docker run --rm -v /usr/local/bin:/out "caddy:${CADDY_VERSION}-builder" \
    sh -c "xcaddy build v$CADDY_VERSION $with --output /out/caddy.new"
  mv /usr/local/bin/caddy.new /usr/local/bin/caddy
  install -d /etc/caddy
  echo "$want" > /etc/caddy/BUILT_FROM
  # Record exactly what got built, so it can be reproduced.
  /usr/local/bin/caddy list-modules --versions --packages > /etc/caddy/MODULES 2>/dev/null || true
fi

# --- users and directories ----------------------------------------------------
id caddy  >/dev/null 2>&1 || useradd --system --home /var/lib/caddy  --shell /usr/sbin/nologin caddy
id consul >/dev/null 2>&1 || useradd --system --home /var/lib/consul --shell /usr/sbin/nologin consul
install -d -o caddy  -g caddy  -m 0750 /var/lib/caddy
install -d -o consul -g consul -m 0750 /var/lib/consul
install -d -m 0700 /var/lib/nomad /etc/unison
install -d -m 0755 /etc/nomad.d /etc/consul.d /var/www/errors
install -d -m 0777 /var/lib/redis-data   # the redis container runs as its own uid
install -d -o unison -g unison -m 0755 /srv/debian   # apt repo, published by rsync (docs/operations.md)

# --- networking facts -----------------------------------------------------------
# The VPC address, from DigitalOcean's metadata service, and the interface it is on.
PRIVATE_IP=$(curl -fsS http://169.254.169.254/metadata/v1/interfaces/private/0/ipv4/address)
PRIVATE_IFACE=$(ip -o -4 addr show | awk -v ip="$PRIVATE_IP" '$4 ~ "^"ip"/" {print $2}')
[[ -n "$PRIVATE_IP" && -n "$PRIVATE_IFACE" ]] || { echo "no private interface found" >&2; exit 1; }
log "private network: $PRIVATE_IFACE $PRIVATE_IP"

# --- config files -----------------------------------------------------------------
sub() { sed -e "s/PRIVATE_IP/$PRIVATE_IP/g" -e "s/PRIVATE_IFACE/$PRIVATE_IFACE/g" "$1"; }
sub files/nomad.hcl  > /etc/nomad.d/nomad.hcl
sub files/consul.hcl > /etc/consul.d/consul.hcl
chown -R consul:consul /etc/consul.d
install -m 0644 files/consul-template.hcl     /etc/consul-template.hcl
install -m 0644 files/caddy.template.json      /etc/caddy/caddy.template.json
[[ -s /etc/caddy/caddy.json ]] || install -o caddy -m 0644 files/caddy.bootstrap.json /etc/caddy/caddy.json
chown caddy /etc/caddy/caddy.json            # consul-template (root) rewrites it; caddy reads it
install -m 0644 files/404.html files/500.html /var/www/errors/
install -m 0644 files/docker-daemon.json      /etc/docker/daemon.json
install -d /etc/systemd/journald.conf.d
install -m 0644 files/journald.conf           /etc/systemd/journald.conf.d/unison.conf
install -m 0755 files/nomad-snapshot          /usr/local/sbin/nomad-snapshot
install -m 0755 files/pg-dump                 /usr/local/sbin/pg-dump
for u in nomad consul consul-template caddy nomad-snapshot pg-dump; do
  install -m 0644 "files/$u.service" "/etc/systemd/system/$u.service"
done
install -m 0644 files/nomad-snapshot.timer files/pg-dump.timer /etc/systemd/system/

# Login keys: the repo's authorized_keys is the whole list.
install -d -o unison -g unison -m 0700 /home/unison/.ssh
grep -v -E '^\s*(#|$)' authorized_keys > /home/unison/.ssh/authorized_keys
chown unison:unison /home/unison/.ssh/authorized_keys
chmod 0600 /home/unison/.ssh/authorized_keys

# --- secrets --------------------------------------------------------------------------
if [[ -d "$SECRETS_DIR" ]]; then
  log "installing secrets from $SECRETS_DIR"
  [[ -s "$SECRETS_DIR/do-dns-token" ]] && {
    umask 077; printf 'DO_AUTH_TOKEN=%s\n' "$(cat "$SECRETS_DIR/do-dns-token")" > /etc/caddy/env
    chown root:caddy /etc/caddy/env; chmod 0640 /etc/caddy/env; }
  [[ -s "$SECRETS_DIR/docker-config.json" ]] && {
    install -d -m 0700 /root/.docker
    install -m 0600 "$SECRETS_DIR/docker-config.json" /root/.docker/config.json; }
  [[ -s "$SECRETS_DIR/backup.env" ]] && (
    set -a; . "$SECRETS_DIR/backup.env"; set +a
    umask 077
    printf 'SPACES_BUCKET=%s\n' "$SPACES_BUCKET" > /etc/unison/backup.env
    printf '[default]\naccess_key = %s\nsecret_key = %s\nhost_base = %s\nhost_bucket = %%(bucket)s.%s\nuse_https = True\n' \
      "$SPACES_KEY" "$SPACES_SECRET" "$SPACES_HOST" "$SPACES_HOST" > /etc/unison/s3cfg )
  [[ -s "$SECRETS_DIR/pg_service.conf" ]] &&
    install -m 0600 "$SECRETS_DIR/pg_service.conf" /etc/unison/pg_service.conf
  rm -rf "$SECRETS_DIR"
fi
[[ -f /etc/caddy/env ]] || { echo "missing /etc/caddy/env (DNS token): pass do-dns-token" >&2; exit 1; }

# --- services ---------------------------------------------------------------------------
log "services"
systemctl daemon-reload
systemctl restart systemd-journald docker
systemctl enable --now consul
until consul members >/dev/null 2>&1; do sleep 1; done
systemctl enable --now nomad caddy
systemctl enable consul-template
systemctl restart consul-template
systemctl reload caddy || systemctl restart caddy
[[ -f /etc/unison/backup.env ]] && systemctl enable --now nomad-snapshot.timer
[[ -f /etc/unison/backup.env && -f /etc/unison/pg_service.conf ]] && systemctl enable --now pg-dump.timer

log "done: $(nomad -v | head -1), $(consul -v | head -1), $(caddy version | cut -d' ' -f1)"
