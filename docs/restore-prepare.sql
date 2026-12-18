-- Run as doadmin against an empty database before pg_restore of a dump
-- (docs/operations.md, "Restoring the database from a dump"). Each item below
-- is a failure seen restoring the RDS dump into DigitalOcean (Dec 2026).

-- doadmin is not a superuser: membership lets it create objects owned by these roles.
GRANT share, cloud TO doadmin;

-- Roles that only hold grants in the dump. Nothing logs in as them.
DO $$ BEGIN
  CREATE ROLE enlil NOLOGIN;            EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE ROLE readonly NOLOGIN;         EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE ROLE scripts_readonly NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- Postgres 15+ no longer lets everyone create in `public`; the source database
-- predates that. Without this, handing public.* objects to share/cloud fails.
GRANT CREATE ON SCHEMA public TO share, cloud;

-- text_hash/bytes_hash call digest() without a schema. pg_restore runs with an
-- empty search_path, and the generated columns on share.text / share.bytes
-- inline these functions at CREATE TABLE time, so digest() is not found and
-- both tables (and everything referencing them) fail. Pre-create them with
-- public.digest; identical behavior. The dump's CREATE FUNCTION then fails
-- harmlessly as a duplicate.
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;

CREATE OR REPLACE FUNCTION public.text_hash(input text)
 RETURNS bytea LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT public.digest(input, 'sha256')
$function$;

CREATE OR REPLACE FUNCTION public.bytes_hash(input bytea)
 RETURNS bytea LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT public.digest(input, 'sha256')
$function$;

ALTER FUNCTION public.text_hash(text) OWNER TO share;
ALTER FUNCTION public.bytes_hash(bytea) OWNER TO share;

-- DigitalOcean does not let doadmin create the moddatetime extension. This is
-- the same trigger in PL/pgSQL: `moddatetime(col)` sets NEW.col to now().
-- The dump's triggers call public.moddatetime(...) and find this instead.
CREATE OR REPLACE FUNCTION public.moddatetime()
 RETURNS trigger LANGUAGE plpgsql
AS $function$
BEGIN
  NEW := jsonb_populate_record(NEW, jsonb_build_object(TG_ARGV[0], now()));
  RETURN NEW;
END
$function$;
