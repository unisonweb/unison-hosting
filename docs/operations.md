# Operations

How to do the things that come up. Everything here runs from a laptop with this
repo checked out, `tofu` (OpenTofu) or `terraform`, `nomad`, `consul`, `jq`, `doctl`
and ssh access to the server (your key in `host/authorized_keys`).

Environment for Terraform:

    export DIGITALOCEAN_TOKEN=...                 # your DO API token (team member)
    export SPACES_ACCESS_KEY_ID=... SPACES_SECRET_ACCESS_KEY=...   # a Spaces key
    export AWS_ACCESS_KEY_ID=$SPACES_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$SPACES_SECRET_ACCESS_KEY  # state backend
    cd terraform && tofu init

## Is it up?

    curl -fsS https://api.unison-lang.org/health        # share
    curl -fsS https://api.unison.cloud/.well-known/jwks.json   # cloud-api
    scripts/tunnel        # then http://localhost:4646 (Nomad) and :8500 (Consul)

On the server (`ssh -p 4122 unison@<ip>`): `nomad job status`,
`nomad alloc logs -job share-next share-next`, `journalctl -u caddy -f`.

## Deploy a new version

For Share, the full walkthrough (migrations, checks, rollback) is
[releasing-share.md](releasing-share.md).


    scripts/new-tags                  # share-api images newer than what runs
    scripts/deploy share <tag>        # a tag from ghcr.io/unisonweb/share-api
    scripts/deploy cloud-api <tag>    # a tag in registry.digitalocean.com/unison/cloud

Deploys are canaries with auto-revert: the new version starts beside the old,
and if it fails its health checks Nomad keeps the old one. Afterwards set the
tag as the default in the job file and commit, so the repo matches reality.

cloud-api images are built elsewhere; push them with
`doctl registry login && docker push registry.digitalocean.com/unison/cloud:<tag>`.

## Secrets

Live in Nomad variables (`nomad/jobs/share-next`, `nomad/jobs/cloud-api`).

    scripts/secrets list
    scripts/secrets set share-next github_secret     # prompts, hidden
    scripts/secrets db                               # database credentials from Terraform

Jobs re-render their secrets and restart within a few seconds of a change.
What each key is for is in the `template` blocks of `jobs/*.hcl`.

The backup is the nightly Nomad snapshot in the `unison-hosting-backups` Spaces
bucket. **It contains the decryption key for every secret**, so access to that
bucket is access to everything.

## Server secrets

Separate from the above: three credentials the server itself uses, installed by
`scripts/provision` (see the top of that script for the variable names):

| What | Used for | Where on the server |
|---|---|---|
| DO API token, DNS scope only | Caddy's certificates (DNS-01) | `/etc/caddy/env` |
| Registry read token | pulling cloud-api / webhook-proxy images | `/root/.docker/config.json` |
| Spaces key | nightly snapshot upload | `/etc/unison/s3cfg` |

To rotate one: create the new credential in DigitalOcean, re-run
`scripts/provision` with it set, then delete the old one.

## Change the server's configuration

Edit `host/`, then `scripts/provision`. It is idempotent: it installs pinned
versions, rewrites config, and restarts what changed. To upgrade Nomad, Consul or
Caddy, change the version at the top of `host/provision.sh` and re-run it.

Debian security updates install automatically; nothing reboots on its own.
Check occasionally with `ssh ... cat /var/run/reboot-required` and reboot at a
quiet time (`sudo reboot`; everything comes back by itself in ~2 minutes).

## Certificates

Automatic (Let's Encrypt via Caddy, DNS-01). The sites Caddy serves are the
Consul keys under `sites/`, set by `scripts/bootstrap`. If certificates stop
renewing, `journalctl -u caddy | grep -i acme` on the server -- usually the DNS
token was revoked or expired.

## Database

Managed by DigitalOcean, which takes automatic daily backups (DO control panel →
Databases → users → Backups shows retention and restore options). To get a shell: `scripts/tunnel db`, then
`psql "$(tofu -chdir=terraform output -raw db_admin_uri | sed 's/@[^:]*:[0-9]*/@localhost:5432/')"`.

### Database settings

Both applications expect these. Terraform sets the server-level ones
(`digitalocean_database_postgresql_config` in `terraform/main.tf`); the rest are
per-database and must be re-applied if the database is ever recreated:

    ALTER DATABASE users SET default_transaction_isolation = 'serializable';
    ALTER DATABASE users SET statement_timeout = '2h';
    ALTER DATABASE users SET random_page_cost = 1.1;
    ALTER ROLE share SET statement_timeout = '120min';
    ALTER ROLE share SET idle_in_transaction_session_timeout = '10min';

### Upgrading Postgres

DigitalOcean retires old major versions on a schedule and will eventually upgrade
for you; better to do it yourself. Fork the cluster in the DO panel, run the
upgrade on the fork, point a test server at it, then change `db_version` in
`terraform/variables.tf` and apply (an in-place upgrade, a few minutes of downtime).

## Rebuild the server from scratch

The droplet holds nothing that isn't in this repo, Postgres, or the snapshot.

1. `tofu apply -replace=digitalocean_droplet.unison`
2. `scripts/provision` with all three server secrets set
3. Restore the secrets: copy the newest snapshot from Spaces and
   `nomad operator snapshot restore <file>` through `scripts/tunnel` -- or set
   them again with `scripts/secrets`.
4. `scripts/bootstrap`
5. Put the apt repo back (below).

DNS points at the reserved IP, which moves to the new droplet; nothing else changes.

## The apt repo

https://debian.unison-lang.org is static files in `/srv/debian` on the server
(Consul KV `static-sites/debian.unison-lang.org = /srv/debian`). Releases are
published from a laptop with `make upload-release` in
[unison-debian](https://github.com/unisonweb/unison-debian), which rsyncs the
repo down, adds the package, re-signs the index with the repository key, and
rsyncs it back. Nothing else writes there and it isn't backed up: after a
rebuild, rsync a copy back from any machine that has one, or re-publish the
current release for each suite and architecture.

## DNS

`terraform/dns.tf` holds every record for unison-lang.org and unison.cloud,
including the company's email records. The domains are registered at
Squarespace with nameservers set to DigitalOcean.

## Costs and alerts

The DigitalOcean billing alert emails the account owner. Set resource alerts
(DO panel → Monitoring) on the droplet for memory > 90% and disk > 80%.
