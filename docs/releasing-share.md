# Releasing a new version of Share

For people who work on [share-api](https://github.com/unisonweb/share-api) and
want their change live on https://share.unison-lang.org. You need ssh access to
the server and nothing else from the DigitalOcean side (no API tokens).

## One-time setup

1. **Your ssh key on the server.** Send your public key to a current maintainer,
   who adds it to [`host/authorized_keys`](../host/authorized_keys) and runs
   `scripts/provision`.
2. **An ssh alias**, so it's just `ssh unison`. Add to `~/.ssh/config`:

       Host unison
         HostName 134.199.138.57      # the server's reserved IP
         Port 4122
         User unison

   Check: `ssh unison true`. For the Nomad web UI, `ssh -L 4646:127.0.0.1:4646 unison`
   then http://localhost:4646.
3. **Tools**: `nomad` (any recent version; the server runs 2.0), `ssh`, and
   this repo checked out. `jq` helps.
4. **Where the server is**: put this in your shell profile so the scripts don't
   need Terraform:

       export UNISON_HOST=134.199.138.57     # the reserved IP; DNS points here too

## Releasing

1. **Merge to `main`** in share-api. CI builds and publishes an image only for
   pushes to `main` (not for PRs), tagged like
   `main_2026-12-16-18-05_gitref-1a2b3c4`. Find it in the "Extract metadata"
   step of the `share-api-docker-build` job, or at
   https://github.com/unisonweb/share-api/pkgs/container/share-api.

2. **Database migrations first**, if the release adds files to share-api's
   `sql/`. The schema is managed by hand. Migrations must work with the version
   that is running now, because it keeps running until the new one is healthy.
   From the server (the database only accepts connections from it):

       ssh unison
       psql "host=private-users-do-user-51494606-0.a.db.ondigitalocean.com port=25060 user=doadmin dbname=users sslmode=require"
       SET ROLE share;          -- objects in schema share are owned by role share
       BEGIN;
       \i /path/to/migration.sql    -- or paste it
       COMMIT;                  -- or ROLLBACK if anything looks wrong

   (Copy the file over first with
   `scp sql/<file>.sql unison:`.) The password is in
   `~/.pgpass` there.

3. **Deploy**:

       scripts/deploy share main_2026-12-16-18-05_gitref-1a2b3c4

   Nomad starts the new version next to the old one and only switches over once
   it passes its health checks (a few minutes: share warms up before it reports
   healthy). If it never becomes healthy, Nomad keeps the old version and the
   deploy reports failure. Nothing is down in either case.

4. **Check it**:

       curl -fsS https://api.unison-lang.org/health
       ssh unison 'nomad job status share-next'

   and click around https://share.unison-lang.org.

5. **Record it**: set the new tag as the default of `share_docker_image_tag` in
   [`jobs/share.hcl`](../jobs/share.hcl) and commit to this repo, so the repo
   says what is running (anyone rebuilding the server deploys that tag).

## When something is wrong

- **Roll back**: `scripts/deploy share <previous tag>` (the default in
  `jobs/share.hcl` is the last recorded release). A migration that already ran
  stays; that's why they must be compatible with the old version.
- **Logs**: `ssh unison 'nomad alloc logs -f -job share-next share-next'`
  (add `-stderr` for errors).
- **Restart without a new version**: `ssh unison 'nomad job restart share-next'`.
- **Clear Share's response cache** (when a logic change makes cached answers
  wrong; see share-api's README):
  `ssh unison 'sudo docker exec $(sudo docker ps -qf name=redis) redis-cli FLUSHALL'`.
  This also logs everyone out.
- **The Nomad UI**: `scripts/tunnel`, then http://localhost:4646.

Settings that aren't secret live in `env` in `jobs/share.hcl`; changing one is a
commit plus `scripts/deploy share <current tag>`. Secrets are Nomad variables,
set with `scripts/secrets` (see `docs/operations.md`).
