-- Fixed disposable managed-bootstrap checkpoint only; not hosted Auth.
-- Runs as the scratch bootstrap superuser after ROLE_BOOTSTRAP and Auth fixture.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $guard$
BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin' OR current_database()<>'postgres'
 OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR current_setting('listen_addresses')<>''
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolsuper)
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='postgres' AND rolcanlogin AND rolcreaterole AND NOT (rolsuper OR rolinherit OR rolcreatedb OR rolreplication OR rolbypassrls))
 OR pg_has_role('postgres','supabase_admin','MEMBER')
 OR to_regnamespace('tw_identity') IS NOT NULL OR to_regnamespace('tw_attachment_http_private') IS NOT NULL
 OR to_regnamespace('extensions') IS NOT NULL
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('service_role','authenticator','supabase_auth_admin') OR rolname LIKE 'tw_attachment_http_%')
 OR to_regclass('auth.users') IS NULL OR to_regclass('auth.sessions') IS NULL
 THEN RAISE EXCEPTION 'Fresh managed disposable PG17 required';END IF;
 IF EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 THEN RAISE EXCEPTION 'Synthetic Auth fixture must be empty';END IF;
END $guard$;
CREATE ROLE service_role NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE ROLE authenticator NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE ROLE supabase_auth_admin NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
ALTER TABLE auth.users ADD COLUMN deleted_at timestamptz;
ALTER TABLE auth.users OWNER TO supabase_auth_admin;
ALTER TABLE auth.sessions OWNER TO supabase_auth_admin;
ALTER SCHEMA auth OWNER TO supabase_auth_admin;
CREATE SCHEMA extensions;
REVOKE ALL ON SCHEMA extensions FROM PUBLIC;
CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
-- Only synthetic domain installation and the existing session/FK reads.
-- No membership in a platform role, elevated installer attribute, Auth DML,
-- login grant to an application role, or machine-authorization grant.
GRANT CREATE ON DATABASE postgres TO postgres;
GRANT USAGE,CREATE ON SCHEMA public TO postgres;
GRANT USAGE ON SCHEMA auth,extensions TO postgres;
GRANT SELECT ON TABLE auth.users,auth.sessions TO postgres;
GRANT REFERENCES(id) ON TABLE auth.users TO postgres;
DO $post$
BEGIN
 IF pg_has_role('postgres','supabase_admin','MEMBER') OR pg_has_role('postgres','supabase_auth_admin','MEMBER')
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('service_role','authenticator','supabase_auth_admin') AND (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
 OR EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid IN (m.roleid,m.member) WHERE r.rolname IN ('service_role','authenticator','supabase_auth_admin'))
 OR has_table_privilege('postgres','auth.users','INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
 OR has_table_privilege('postgres','auth.sessions','INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
 OR NOT has_table_privilege('postgres','auth.users','SELECT')
 OR NOT has_table_privilege('postgres','auth.sessions','SELECT')
 OR NOT has_column_privilege('postgres','auth.users','id','REFERENCES')
 OR NOT EXISTS(SELECT 1 FROM pg_extension e JOIN pg_namespace n ON n.oid=e.extnamespace WHERE e.extname='pgcrypto' AND n.nspname='extensions')
 THEN RAISE EXCEPTION 'Managed synthetic platform privilege mismatch';END IF;
END $post$;
COMMIT;
