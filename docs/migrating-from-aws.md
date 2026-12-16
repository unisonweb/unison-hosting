# Migrating from AWS (one-time; delete this file when done)

Until December 2026 these services ran on AWS (us-west-2), from the `infra` and
`jobs` repositories. This is the plan for moving them here and then closing the
AWS account outright: the company is dissolving, and turning the account off is
simpler than finding and deleting everything in it. Nothing else in this repo
depends on that history.

Where things stand (2026-12-14): share and cloud-api are served from a single
AWS box (the "survival box", 34.216.161.197) against RDS; the old fleet's
share-next and nimbus are stopped. Target: DigitalOcean on **Wednesday
2026-12-16**, AWS account closed about a week later.

## What moves, and where

| AWS | DigitalOcean | How |
|---|---|---|
| RDS Postgres 15 `users` (~74 GB) | Managed Postgres 17 `users` | dump at a replication slot's snapshot, restore, then logical replication until cutover ([Database](#database)) |
| Vault + Nomad variables | Nomad variables | `infra/bin/vault-to-nomad-vars` through `scripts/tunnel`, then `scripts/secrets db` |
| ECR images: `cloud`, `nimbus-outbound-proxy` | `registry.digitalocean.com/unison/...` | copied (done) |
| Route53 zones | DigitalOcean DNS (`terraform/dns.tf`) or Squarespace | see [DNS](#dns-every-route53-zone) |
| `debian.unison-lang.org` (S3 + CloudFront) | `/srv/debian` on the server, served by Caddy | rsync; published with `unison-debian/publish` |
| S3 `unison-cloud-user-blobs-prod` (525 GB) | nothing | public-cloud data; deleted with the account |

## DNS: every Route53 zone

Domains are registered at Squarespace (except `stew.casa`), so moving a zone is
changing its nameservers there. Caddy gets certificates through DigitalOcean
DNS, so the zones carrying the API names must be on DigitalOcean before the
server can serve them.

| Route53 zone | Goes to | Notes |
|---|---|---|
| `unison.cloud` | DigitalOcean (`dns.tf`) | Company Google Workspace mail (MX, SPF, DKIM, DMARC) plus HubSpot/ConvertKit records: check mail after the switch. `omnified.unison.cloud` stays delegated to a Route53 zone in some *other* AWS account (it isn't in ours); unknown purpose, unaffected. |
| `unison-lang.org` | DigitalOcean (`dns.tf`) | **Blocked**: DigitalOcean says the domain "already exists" in another DO account. Find that account (an old personal or company one) and delete the zone there, or ask DO support to release it (they verify with a TXT record). Fallback below. |
| `unison-services.cloud` | Squarespace DNS | The public cloud's domain; its service records die with it. Keep only `_psl` TXT (it is on the Public Suffix List; dropping the domain later means a PSL removal PR) and the three Google verification CNAMEs. |
| `us-west-2.` / `us-east-1.` / `us-east-2.unison-lang.org` | nowhere | Fleet internals. Their delegations are not copied. |
| `stew.casa` | Stew's | Personal, registered at Gandi. Its records point at the old fleet load balancer. |

Records deliberately not carried into `dns.tf` (dead with the fleet): `staging.*`,
`share-prev`, `nimbus-unison`, `unisonbyoc`, `public`, `public-staging`,
`*.staging-byoc`, `services.staging`, `stripe.staging`. `api.survival` /
`cloud.survival.unison-lang.org` stay in Route53 only and go with it.

**If `unison-lang.org` can't come to DigitalOcean by Tuesday**: host its zone at
Squarespace (copy the `unison_lang_org_*` records from `dns.tf` by hand) and have
Caddy get the `api.unison-lang.org` and `debian.unison-lang.org` certificates
by HTTP challenge instead of DNS (a second TLS automation policy in
`host/files/caddy.template.json` for those subjects, without the `dns`
challenge). Those two certificates are then issued only once DNS points at the
server, i.e. a minute or two of TLS errors right after the switch.

## Database

**What it is** (Dec 2026): one database `users`, ~74 GB. Nearly everything is in
schema `share` (owned by role `share`) and schema `cloud` (owned by `cloud`); a
few tables in `public`. Extensions: btree_gin, citext, moddatetime,
pg_stat_statements, pg_trgm, pgcrypto, uuid-ossp.

**How it moves**: `scripts/migrate-db` (read its header). A logical replication
slot on RDS exports a snapshot; the dump is taken at exactly that snapshot and
restored here; a subscription then replays everything RDS did since and keeps
following it. At cutover the services stop, the subscription catches up in
seconds, sequences are copied, and it detaches. Downtime is minutes, not the ~90
of a dump and restore.

What RDS needs first (production; do it at a quiet time):

1. `rds.logical_replication = 1` in parameter group `travis-postgres-15` (shared
   with `users-staging`, which is fine), then reboot `users`. It is Multi-AZ:
   a minute or two of connection errors.

       aws rds modify-db-parameter-group --db-parameter-group-name travis-postgres-15 \
         --parameters ParameterName=rds.logical_replication,ParameterValue=1,ApplyMethod=pending-reboot
       aws rds reboot-db-instance --db-instance-identifier users

2. `scripts/migrate-db source-prepare`. **The step that can hurt production if
   skipped or reordered**: 20 tables have no primary key, and once a table is in
   a publication, UPDATE/DELETE on it fails unless it has a replica identity. This
   sets one on each (a unique index where one fits, else FULL), then creates the
   `do_migration` role and publication.

Things to know while replication runs:

- **No schema changes.** Replication carries rows, not DDL: no share or cloud-api
  deploys that migrate the database until cutover.
- **The slot holds WAL on RDS** until DigitalOcean confirms it. If the
  subscription stops, RDS storage fills; watch `scripts/migrate-db status`, and
  `abort` (drops the slot) if giving up.
- Triggers and foreign keys don't fire on the replica, by design: rows arrive
  exactly as RDS wrote them (`updated_at` included).
- Sequences aren't replicated; `cutover` copies them.
- The subscription reaches RDS through a relay on the survival box
  (`relay-up`), open only to the DO database's address (assumed to be its public
  IP; if the subscription can't connect, check the relay with
  `sudo docker logs pg-relay` there and set `DO_DB_EGRESS_IP`).

**The restore** (`scripts/migrate-db restore`) first runs
[`migration-prepare-restore.sql`](migration-prepare-restore.sql), which works
around what a plain restore trips over: doadmin is not a superuser, Postgres 15+
locks down schema `public`, doadmin may not create the `moddatetime` extension
(replaced by an equivalent plpgsql function), and `text_hash`/`bytes_hash` call
`digest()` without a schema. After pg_restore it applies
[`migration-after-restore.sql`](migration-after-restore.sql) (settings pg_dump
does not carry). pg_restore exits 1; the trial restore had 47 error lines, all
expected (the real one, after `source-prepare`, adds 171 × `role "do_migration"
does not exist` for that role's grants and one more `SET ROLE "postgres"` for
the publication's owner; both harmless):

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

Anything else needs a look. The trial (2026-12-12) took 7 min to dump, 2 to
copy, 71 to restore, and matched RDS table for table. The real run (slot at
2026-12-16 00:43 UTC; restore 04:17-05:33; subscribed 05:37) caught up the
backlog within a minute of subscribing.

## Schedule

Commands run from this repo with the Terraform environment from
`docs/operations.md`; `aws` commands need the infra repo's credentials
(`direnv exec ~/devel/infra/us-west-2 ...`).

### Before Tuesday (as early as possible)

- **Nameservers for `unison.cloud`** at Squarespace → `ns1/ns2/ns3.digitalocean.com`.
  The DigitalOcean zone already serves exactly what Route53 does (API names →
  the survival box), so this changes nothing visible. Check:
  `dig +short NS unison.cloud`, `dig +short api.unison.cloud @ns1.digitalocean.com`,
  and send mail to and from an @unison.cloud address.
- **`unison-lang.org`**: clear the DigitalOcean conflict, `tofu apply` (without
  `-exclude`), then switch its nameservers the same way. Otherwise take the
  fallback above.
- **`unison-services.cloud`**: set up the few records at Squarespace and switch
  to Squarespace's nameservers.
- The DigitalOcean DNS token for Caddy (domain read/write).

### Tuesday: server up, replication running

1. `scripts/provision` (see `docs/operations.md`).
2. Secrets: `infra/bin/vault-to-nomad-vars` with `NOMAD_ADDR` through
   `scripts/tunnel`; `scripts/secrets db`;
   `scripts/secrets set share-next support_webhook_url`.
3. Smoke test against the trial database on the test names:

       SITES="api.do-test.unison-lang.org=share-next-http cloud.do-test.unison-lang.org=cloud-api-http" \
         STATIC_SITES="" scripts/bootstrap

   Check: a definition from share, cloud-api's JWKS, a TLS handshake on
   `cloud.do-test...:29183`. Then **stop both jobs** (`nomad job stop share-next`,
   `nomad job stop cloud-api` through `scripts/tunnel`): from here on the
   database belongs to replication, and anything writing to it would conflict.
4. Pre-issue the production certificates: through `scripts/tunnel`,
   `consul kv put` the production `sites/` keys (`scripts/bootstrap` lists them)
   and `static-sites/debian.unison-lang.org=/srv/debian`. With the jobs stopped
   nothing is served, but Caddy gets the certificates by DNS challenge now.
5. Apt repo: copy it over and check before pointing DNS at it.

       aws s3 sync s3://unison-debian-repo/ /tmp/debian/
       rsync -rlt --chmod=D755,F644 -e 'ssh -p 4122' /tmp/debian/ unison@<server-ip>:/srv/debian/
       curl --resolve debian.unison-lang.org:443:<server-ip> https://debian.unison-lang.org/dists/trixie/InRelease
       tofu apply -var debian_from_droplet=true    # then set the default to true and commit

6. RDS: logical replication on, reboot, `scripts/migrate-db source-prepare`,
   `scripts/migrate-db relay-up` ([Database](#database)).
7. Fresh database, then the dump/restore at the slot's snapshot:

       tofu -chdir=terraform apply -replace=digitalocean_database_db.users
       scripts/migrate-db dump      # ~10 min
       scripts/migrate-db copy      # ~2 min
       scripts/migrate-db restore   # ~70 min in the background
       scripts/migrate-db status    # until "end", and the error list as above
       scripts/migrate-db subscribe
       scripts/migrate-db status    # "behind" falls to a few KB and stays there

   Leave it running overnight; check `status` in the morning.

### Wednesday: cutover (~15 minutes of downtime)

1. `scripts/migrate-db status`: subscription running, little behind.
2. Stop the services on AWS, on the survival box:
   `ssh -p 4122 unison@34.216.161.197 'nomad job stop share-next; nomad job stop cloud-api'`
   (and make sure the old fleet's `cloud-api` is stopped too).
3. `scripts/migrate-db cutover`: refuses while anything is still connected as
   share/cloud; waits for the replica, copies sequences, detaches.
4. `scripts/bootstrap` (production names; starts the jobs here).
5. `tofu apply -var serve_from_droplet=true`, then set the default to `true` and
   commit. API records have a 60s TTL.
6. Verify (`docs/operations.md`, "Is it up?"). BYOC clusters reconnect on their
   own: their old connections died with the survival box's cloud-api.
7. `scripts/migrate-db relay-down`.

**Going back** before step 4 is restarting the jobs on the survival box: RDS
was never changed. After step 4, writes land on DigitalOcean only, so going
back means losing them.

## Closing the AWS account (about a week after cutover)

Before closing, take what is worth keeping; after, it is gone.

- **Vault**: export every KV secret to an encrypted file kept offline (it holds
  more than the services needed, e.g. third-party accounts).
- **S3**: look through and download anything wanted. Not needed by anything
  here: `unison-billing`, `unison-certs`, `unison-demos`, `unison-share-ui`,
  `unison-arm64`, `unison-infra*`, `annexrisk-terraform-state`,
  `unison-cloud-*` (public cloud and old BYOC test clusters),
  `elasticbeanstalk-*`, `unisons3*`, `enlil-drone-cache-bucket`,
  `bulk-policy-migration-*`.
- **DynamoDB**: `CloudState*`, `stew-*`, `runarcluster-state`, `test-load`,
  `MusicCollection`: public cloud and test clusters.
- DNS fully moved ([DNS](#dns-every-route53-zone)), apt repo served from here.
- Nothing in the unisonweb GitHub repos uses AWS (the exercism and test-runner
  workflows push to Exercism's own account).
- No reserved instances, savings plans or Route53-registered domains, so nothing
  keeps billing once the account is closed.

Then close it (root user: Account → Close account). Afterwards, here: delete
this file, `scripts/migrate-db`, `docs/migration-*.sql`, the `do_test` records,
`aws_ip` and the CloudFront records in `dns.tf`, and the `serve_from_droplet` /
`debian_from_droplet` variables.
