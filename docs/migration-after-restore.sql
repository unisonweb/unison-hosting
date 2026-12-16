-- Run as doadmin after pg_restore (scripts/migrate-db restore does).
-- Migration only; delete with docs/migrating-from-aws.md. Settings pg_dump does
-- not carry; the same list is in docs/operations.md.
ALTER DATABASE users SET default_transaction_isolation = 'serializable';
ALTER DATABASE users SET statement_timeout = '2h';
ALTER DATABASE users SET random_page_cost = 1.1;
ALTER ROLE share SET statement_timeout = '120min';
ALTER ROLE share SET idle_in_transaction_session_timeout = '10min';
ALTER ROLE readonly SET search_path = "$user", public, share, cloud;
ALTER ROLE scripts_readonly SET search_path = "$user", public, share, cloud;
-- pg_dump copies RDS's do_migration publication (scripts/migrate-db
-- source-prepare); on this side it would only confuse.
DROP PUBLICATION IF EXISTS do_migration;
