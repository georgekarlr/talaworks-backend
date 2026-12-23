-- Synthetic compatibility prelude only. Not a Supabase Auth implementation.
-- Run after the existing minimal Auth fixture, before the legacy domain schema.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR current_database()<>'postgres'
 OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR current_setting('listen_addresses')<>''
 OR to_regnamespace('tw_identity') IS NOT NULL
 OR to_regnamespace('tw_attachment_http_private') IS NOT NULL
 OR to_regnamespace('extensions') IS NOT NULL
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('service_role','authenticator','supabase_admin','supabase_auth_admin') OR rolname LIKE 'tw_attachment_http_%')
 OR to_regclass('auth.users') IS NULL OR to_regclass('auth.sessions') IS NULL
 THEN RAISE EXCEPTION 'Fresh isolated PG17 Auth fixture required';END IF;
 IF EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 THEN RAISE EXCEPTION 'Synthetic Auth fixture must be empty';END IF;
END $guard$;
-- Names needed by historical REVOKE and catalog checks. No LOGIN, no
-- elevated attributes, no membership, no password, no hook registration.
CREATE ROLE service_role NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE ROLE authenticator NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE ROLE supabase_admin NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE ROLE supabase_auth_admin NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
ALTER TABLE auth.users ADD COLUMN deleted_at timestamptz;
-- Preserve the minimal Auth functions; this is not an authentication server.
ALTER TABLE auth.users OWNER TO supabase_auth_admin;
ALTER TABLE auth.sessions OWNER TO supabase_auth_admin;
CREATE SCHEMA extensions;
REVOKE ALL ON SCHEMA extensions FROM PUBLIC;
CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
DO $post$
BEGIN
 IF EXISTS(SELECT 1 FROM pg_roles r WHERE rolname IN ('service_role','authenticator','supabase_admin','supabase_auth_admin')
  AND (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
 OR EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid IN (m.roleid,m.member) WHERE r.rolname IN ('service_role','authenticator','supabase_admin','supabase_auth_admin'))
 OR NOT EXISTS(SELECT 1 FROM pg_extension e JOIN pg_namespace n ON n.oid=e.extnamespace WHERE e.extname='pgcrypto' AND n.nspname='extensions')
 THEN RAISE EXCEPTION 'Synthetic platform baseline mismatch';END IF;
END $post$;
COMMIT;
