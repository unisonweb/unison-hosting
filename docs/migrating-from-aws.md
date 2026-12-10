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

5. **Trial restore.** Restore a dump (below) into the new database, set the
   database settings from `docs/operations.md`, then load secrets and bring the
   services up on test hostnames that don't touch production:

       UNISON_HOST=<ip> NOMAD_ADDR=... infra/bin/vault-to-nomad-vars   # via scripts/tunnel
       scripts/secrets db
       scripts/secrets set share-next support_webhook_url   # SHARE_SUPPORT_TICKET_WEBHOOK_URI in the old jobs/share.hcl
       SITES="api.do-test.unison-lang.org=share-next-http cloud.do-test.unison-lang.org=cloud-api-http" scripts/bootstrap

   (Test names need records in whichever DNS is live -- Route53 until step 7.)
   Check: a definition query to share, cloud-api's JWKS, a BYOC TLS handshake on 29183.

6. **Cutover** (a maintenance window of roughly an hour):
   - Stop `share-next` and `cloud-api` on AWS (`nomad job stop`), so nothing writes.
   - Final dump and restore; re-apply the database settings.
   - `scripts/bootstrap` with the production hostnames (the default).
   - In Route53, point `api.unison-lang.org`, `api.unison.cloud` and
     `*.byoc.unison.cloud` at the new reserved IP (TTL 60).
   - Verify; BYOC clusters reconnect on their own.

7. **DNS.** Once stable, change the nameservers for unison-lang.org and unison.cloud
   at Squarespace to ns1/ns2/ns3.digitalocean.com. Check company email still flows
   (send a test message to and from a @unison.cloud address).

8. **Tear down AWS** (except the apt repo), then this file.

## Dump and restore

From a machine that can reach RDS (inside the AWS VPC), with the RDS master
credentials:

    pg_dump -h <rds-host> -U postgres -d users -Fd -j 4 --no-owner --no-privileges -f users.dump

Copy `users.dump/` to the DO server, then restore from there into the private
database endpoint as `doadmin`:

    pg_restore -h <db_private_host> -p 25060 -U doadmin -d users -j 4 --no-owner --role=doadmin users.dump

`--no-owner --no-privileges` because RDS and DigitalOcean have different
administrative roles; afterwards grant the application roles what they had:

    GRANT ALL ON SCHEMA public TO share, cloud;
    GRANT ALL ON ALL TABLES IN SCHEMA public TO share, cloud;
    GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO share, cloud;
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO share, cloud;
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO share, cloud;

(Check the original grants with `\dp` on RDS first and reproduce them exactly if
they differ; the trial restore is where to find out.)
