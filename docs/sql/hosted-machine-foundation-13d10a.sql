-- 13D10A: additive, disabled hosted-machine foundation.
-- Target: existing TalaWorks database only; project selected by operator
-- through the management connection. Not a general-purpose installer.
-- Existing 13D7L review draft remains unchanged. This migration creates
-- no executable machine functions, grants, users, registry rows or gates.
-- One atomic DO statement: any invariant failure rolls back all new DDL.
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $install$
DECLARE
 installer oid;
 candidate oid[];
 ns oid;
 registry oid;
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres'
 THEN RAISE EXCEPTION 'Unexpected foundation installer'; END IF;
 SELECT oid INTO STRICT installer FROM pg_catalog.pg_roles
 WHERE rolname=current_user AND (rolcreaterole OR rolsuper);
 IF NOT pg_catalog.has_database_privilege(current_user,current_database(),'CREATE')
 THEN RAISE EXCEPTION 'Installer cannot create schema'; END IF;
 IF pg_catalog.to_regnamespace('tw_identity') IS NULL
 OR pg_catalog.to_regclass('tw_identity.data_intake_gate') IS NULL
 OR pg_catalog.to_regclass('tw_identity.attachment_reservations') IS NULL
 OR pg_catalog.to_regclass('tw_identity.approval_output_reservations') IS NULL
 OR pg_catalog.to_regclass('tw_identity.multipart_upload_sessions') IS NULL
 THEN RAISE EXCEPTION 'Canonical foundation prerequisites absent'; END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g
 CROSS JOIN LATERAL pg_catalog.jsonb_each(pg_catalog.to_jsonb(g)) j
 WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login') AND rolcanlogin)
 THEN RAISE EXCEPTION 'Storage gates or legacy login not disabled'; END IF;
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname LIKE 'tw_attachment_http_%')
 OR pg_catalog.to_regnamespace('tw_attachment_http_private') IS NOT NULL
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
 WHERE (n.nspname='public' AND left(p.proname,19)='tw_attachment_http_')
 OR (n.nspname='tw_identity' AND p.proname='attachment_http_claims_match'))
 THEN RAISE EXCEPTION 'Machine foundation already exists or conflicts'; END IF;
 CREATE ROLE tw_attachment_http_transfer NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
 CREATE ROLE tw_attachment_http_cleanup NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
 CREATE ROLE tw_attachment_http_owner NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
 CREATE ROLE tw_attachment_http_cleanup_owner NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
 CREATE ROLE tw_attachment_http_guard_owner NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
 CREATE ROLE tw_attachment_http_hook_owner NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
 CREATE SCHEMA tw_attachment_http_private;
 REVOKE ALL ON SCHEMA tw_attachment_http_private FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,
 tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
 CREATE TABLE tw_attachment_http_private.registry(
 purpose text PRIMARY KEY CHECK(purpose IN ('transfer','cleanup')),
 subject uuid NOT NULL UNIQUE,
 enabled boolean NOT NULL DEFAULT false
 );
 ALTER TABLE tw_attachment_http_private.registry ENABLE ROW LEVEL SECURITY;
 REVOKE ALL ON TABLE tw_attachment_http_private.registry FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,
 tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
 -- Atomic install invariants: reject unexpected default grants or role
 -- creator memberships rather than weakening global ACLs. No post-install
 -- test or separate query is part of this migration.
 SELECT array_agg(oid ORDER BY oid) INTO candidate FROM pg_catalog.pg_roles
 WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner');
 ns:=pg_catalog.to_regnamespace('tw_attachment_http_private');
 registry:=pg_catalog.to_regclass('tw_attachment_http_private.registry');
 IF coalesce(cardinality(candidate),0)<>6 OR EXISTS(
 SELECT 1 FROM pg_catalog.pg_roles WHERE oid=ANY(candidate)
 AND (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_auth_members m WHERE m.member=ANY(candidate)
 OR (m.roleid=ANY(candidate) AND m.member<>installer))
 THEN RAISE EXCEPTION 'Unexpected machine role or membership'; END IF;
 IF ns IS NULL OR registry IS NULL
 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_namespace WHERE oid=ns AND nspowner=installer)
 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_class WHERE oid=registry AND relnamespace=ns AND relowner=installer
 AND relkind='r' AND relrowsecurity AND NOT relforcerowsecurity)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_namespace n CROSS JOIN LATERAL pg_catalog.aclexplode(coalesce(n.nspacl,pg_catalog.acldefault('n',n.nspowner))) a
 WHERE n.oid=ns AND a.grantee<>installer)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_class c CROSS JOIN LATERAL pg_catalog.aclexplode(coalesce(c.relacl,pg_catalog.acldefault('r',c.relowner))) a
 WHERE c.oid=registry AND a.grantee<>installer)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_attribute c CROSS JOIN LATERAL pg_catalog.aclexplode(c.attacl) a WHERE c.attrelid=registry AND a.grantee<>installer)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid=registry)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid=registry AND NOT tgisinternal)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.pronamespace=ns)
 THEN RAISE EXCEPTION 'Foundation must remain empty and inaccessible'; END IF;
END $install$;
