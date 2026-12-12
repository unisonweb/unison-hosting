# Migrating from AWS (one-time; delete this file when done)

Until December 2026 these services ran on AWS (us-west-2), from the `infra` and
`jobs` repositories. This is the checklist for moving them here. Nothing else in
this repo depends on that history.

## What moves, and where

| AWS | DigitalOcean | How |
|---|---|---|
| RDS Postgres 15 `users` (~77 GB) | Managed Postgres 17 `users` | dump and restore (below) |
| Vault + Nomad variables | Nomad variables | `infra/bin/vault-to-nomad-vars` through a tunnel, then `scripts/secrets db` |
| ECR images: `cloud`, `nimbus-outbound-proxy` | `registry.digitalocean.com/unison/...` | `docker pull` / `tag` / `push` |
| Route53 zones | DigitalOcean DNS (`terraform/dns.tf`) | change nameservers at Squarespace |
| S3 `unison-cloud-user-blobs-prod` (525 GB) | nothing | public-cloud data; deleted with the AWS account |
| `debian.unison-lang.org` (S3 + CloudFront) | stays on AWS for now | moved separately later |

## Steps

1. **DigitalOcean account.** Owner creates the team and invites the maintainer.
   Create, by hand: a Spaces bucket `unison-hosting-tfstate` (Terraform state), a
   Spaces key, a personal API token, and a DNS-only API token for Caddy.

2. **Infrastructure.** `cd terraform && tofu init && tofu apply`. Creating the DNS
   zones here is harmless: nothing uses them until the nameservers change.

3. **Images.** Copy the two private images from ECR to the DO registry at the tags
   in `jobs/*.hcl`.

4. **Server.** `scripts/provision` (with `DO_DNS_TOKEN`, `REGISTRY_DOCKER_CONFIG`,
   `SPACES_KEY`, `SPACES_SECRET` set).

5. **DNS first.** Caddy gets certificates through DigitalOcean DNS, so
   DigitalOcean must be authoritative before anything here can serve HTTPS. With
   `serve_from_droplet = false` the DO zones are identical to Route53 (the API
   names still point at AWS), so: change the nameservers for unison-lang.org and
   unison.cloud at Squarespace to ns1/ns2/ns3.digitalocean.com, wait for it to
   propagate, and check company email still flows (a test message to and from a
   @unison.cloud address).

6. **Trial restore.** Restore a dump (below) into the new database, set the
   database settings from `docs/operations.md`, then load secrets and bring the
   services up on the test names (`api.do-test` / `cloud.do-test`, in `dns.tf`):

       infra/bin/vault-to-nomad-vars        # with NOMAD_ADDR through scripts/tunnel
       scripts/secrets db
       scripts/secrets set share-next support_webhook_url   # SHARE_SUPPORT_TICKET_WEBHOOK_URI in the old jobs/share.hcl
       SITES="api.do-test.unison-lang.org=share-next-http cloud.do-test.unison-lang.org=cloud-api-http" scripts/bootstrap

   Check: a definition query to share, cloud-api's JWKS, a BYOC TLS handshake on 29183.

7. **Cutover** (a maintenance window of roughly an hour):
   - Stop `share-next` and `cloud-api` on AWS (`nomad job stop`), so nothing writes.
   - Final dump and restore; re-apply the database settings.
   - `scripts/bootstrap` with the production hostnames (the default).
   - Set `serve_from_droplet = true` and `tofu apply` (records have a 60s TTL).
   - Verify; BYOC clusters reconnect on their own.

8. **Tear down AWS** (except the apt repo). Then delete this file, the `do_test`
   records and `aws_load_balancer_ip` in `dns.tf`, and the `serve_from_droplet`
   variable.

## Dump and restore

What the source database looks like (Dec 2026): one database `users`, ~74 GB.
Nearly everything is in schema `share` (owned by role `share`) and schema
`cloud` (owned by `cloud`); a few tables in `public`. Extensions: btree_gin,
citext, moddatetime, pg_stat_statements, pg_trgm, pgcrypto, uuid-ossp.

**Dump** from a machine inside the AWS VPC, as the RDS master user `postgres`,
keeping owners and grants (the roles have the same names on DigitalOcean):

    pg_dump -h <rds-host> -U postgres -d users -Fd -j 4 -Z zstd:3 -f users.dump

**Prepare** the empty DigitalOcean database by running
[`migration-prepare-restore.sql`](migration-prepare-restore.sql) as `doadmin`.
It works around what a plain restore trips over: doadmin is not a superuser,
Postgres 15+ locks down schema `public`, doadmin may not create the
`moddatetime` extension (replaced by an equivalent plpgsql function), and
`text_hash`/`bytes_hash` call `digest()` without a schema. To start over,
recreate the database with
`tofu apply -replace=digitalocean_database_db.users` and prepare again.

**Restore** from the droplet (closest to the database's private endpoint).
It takes about 70 minutes:

    pg_restore -h <db_private_host> -p 25060 -U doadmin -d users -j 4 users.dump 2> errors.log

pg_restore exits 1. The trial restore had 47 error lines, all expected:

- 41 × `must be able to SET ROLE "postgres"`: six `public` tables and the
  extensions are owned by `postgres`; they restore owned by doadmin instead.
- `permission denied to change default privileges` (for role `postgres`).
- `permission denied to create extension "moddatetime"`, then
  `extension "moddatetime" does not exist` on its comment.
- `function "text_hash"` / `"bytes_hash"` `already exists`: pre-created.
- `relation "sandboxed_terms" does not exist` on
  `REFRESH MATERIALIZED VIEW share.user_component_summary_digest`. Since
  Postgres 17, refreshes run with a fixed `search_path`, and the function behind
  that view names tables without a schema. The view stays empty; nothing reads
  it (share-api calls the function directly, which works).

Anything else needs a look.

**Settings** that pg_dump does not carry, re-applied as `doadmin`:

    ALTER DATABASE users SET default_transaction_isolation = 'serializable';
    ALTER DATABASE users SET statement_timeout = '2h';
    ALTER DATABASE users SET random_page_cost = 1.1;
    ALTER ROLE share SET statement_timeout = '120min';
    ALTER ROLE share SET idle_in_transaction_session_timeout = '10min';
    ALTER ROLE readonly SET search_path = "$user", public, share, cloud;
    ALTER ROLE scripts_readonly SET search_path = "$user", public, share, cloud;

Then compare row counts for a few large tables on both sides before switching
anything over.
