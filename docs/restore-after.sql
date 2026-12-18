-- Run as doadmin after pg_restore (docs/operations.md, "Restoring the database
-- from a dump"). Settings pg_dump does not carry; the same list is in
-- docs/operations.md, "Database settings". If restoring into a database not
-- named `users`, change the name below.
ALTER DATABASE users SET default_transaction_isolation = 'serializable';
ALTER DATABASE users SET statement_timeout = '2h';
ALTER DATABASE users SET random_page_cost = 1.1;
ALTER ROLE share SET statement_timeout = '120min';
ALTER ROLE share SET idle_in_transaction_session_timeout = '10min';
ALTER ROLE readonly SET search_path = "$user", public, share, cloud;
ALTER ROLE scripts_readonly SET search_path = "$user", public, share, cloud;

-- pg_restore can drop grants (it did in the move from AWS: share lost SELECT
-- on public.cloud_users, granted to PUBLIC, and /health returned 500 until it
-- was put back). Before pointing the services at a restored database, compare
-- has_table_privilege for share and cloud against the original, if it still
-- exists, and copy any missing GRANTs, including those TO PUBLIC.
