# unison-hosting

Everything needed to run Unison's hosted services:

- **Share** (`share-api`): the code hosting site's API at `https://api.unison-lang.org`.
  The web UI (`share.unison-lang.org`) is a static site on Netlify and is not in this repo.
- **cloud-api**: the control plane that BYOC (bring-your-own-cloud) Unison clusters
  register with and authenticate against, at `https://api.unison.cloud`,
  `https://<cluster>.byoc.unison.cloud`, and TLS on port 29183.

It is deliberately small: one server, one managed database, on DigitalOcean.
If you are new here, read this file, then [`docs/operations.md`](docs/operations.md).

## What runs where

```
                        DigitalOcean (sfo3)
   ┌──────────────────────────────────────────────────────────┐
   │  droplet "unison" (Debian, 16 GB)                        │
   │                                                          │
   │   Caddy :80 :443 :29183   TLS (Let's Encrypt, DNS-01)    │
   │     │  routes come from Consul KV  sites/<hostname>      │
   │     ▼                                                    │
   │   Nomad (server + client, one node)                      │
   │     ├─ share-next   (ghcr.io/unisonweb/share-api)        │
   │     │    └─ webhook proxy (squid) for outbound webhooks  │
   │     ├─ cloud-api    (private registry)                   │
   │     └─ redis        (sessions; data on the droplet)      │
   │   Consul (one node)  service discovery + KV              │
   │   /srv/debian        the apt repo, static files          │
   │                                                          │
   │   nightly: Nomad snapshot ──► Spaces bucket              │
   └───────────────┬──────────────────────────────────────────┘
                   │ private network
   ┌───────────────▼────────────┐   ┌─────────────────────────┐
   │ Managed PostgreSQL "users" │   │ DigitalOcean DNS        │
   │ (all Share + cloud data,   │   │ unison-lang.org         │
   │  daily backups by DO)      │   │ unison.cloud            │
   └────────────────────────────┘   └─────────────────────────┘
```

**All persistent data lives in Postgres.** The droplet is disposable: it can be
destroyed and rebuilt from this repo, plus one Nomad snapshot that holds the
application secrets (see [Secrets](#secrets)). Redis holds only login sessions.
The apt repo (debian.unison-lang.org, <100 MB) is re-published from a laptop
after a rebuild (`docs/operations.md`).

## Layout

| Path | What it is |
|---|---|
| `terraform/` | All DigitalOcean resources: droplet, firewall, IP, database, DNS, Spaces, registry. |
| `host/` | `provision.sh` turns a stock Debian droplet into the server. Re-runnable; config files beside it. |
| `jobs/` | Nomad job specs for share, cloud-api and redis. |
| `scripts/` | Helpers run from your laptop: provisioning, deploying, secrets, tunnels. (`migrate-db` is for the one-time move from AWS.) |
| `docs/operations.md` | How to do things: deploy a new version, rotate a secret, restore, rebuild the server. |
| `docs/releasing-share.md` | For share-api developers: getting access and releasing a new version of Share. |

## Access

- **DigitalOcean**: the team is owned by Unison Computing. Ask the owner for a member invite.
- **The server**: `ssh -p 4122 unison@<ip>` (key-only; keys in `host/authorized_keys`).
  Nomad and Consul UIs are not exposed; use `scripts/tunnel` and open
  `http://localhost:4646` / `http://localhost:8500`.

## Secrets

Application secrets (database credentials, signing keys, OAuth secrets, ...) live in
**Nomad variables** on the server, encrypted by Nomad. A nightly Nomad snapshot to the
Spaces bucket is their backup -- and contains the key that decrypts them, so treat the
bucket as secret. `scripts/secrets` lists and sets them. Nothing secret is committed here.

The few secrets the server itself needs (a DNS API token for certificates, a registry
pull token, a Spaces key for backups) are written by `scripts/provision` from your
environment, never stored in git.

## Cost

About $180/month: droplet ~$98, Postgres ~$61-74, Spaces $5, registry $5.
