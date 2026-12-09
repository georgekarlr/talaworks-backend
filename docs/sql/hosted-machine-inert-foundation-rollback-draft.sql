-- 13D7L: EMPTY FOUNDATION ROLLBACK REVIEW DRAFT. NEVER APPLY AS-IS.
-- ONLY if separately installed and proven never activated, with no dependent
-- later phase or uncertain work. Not a backup or general rollback.
-- Exact target, administrator, installed schema/constraint/ACL fingerprint,
-- all-role dependency inventory and rollback approval must be reviewed first.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
-- Deliberate review interlock: this file is a draft under docs/sql, not a migration.
-- A separately reviewed installation must replace this interlock, pin the
-- authorized target/administrator and accepted preflight snapshot, and explicitly
-- decide the transaction boundary. Do not remove it to bypass recovery review.
DO $review$ BEGIN
 RAISE EXCEPTION '13D7L review draft: not authorized for execution';
END $review$;
DO $identity$ BEGIN
 IF current_user<>session_user THEN RAISE EXCEPTION 'Installer identity not pinned'; END IF;
END $identity$;
-- Prevent a concurrent registry write during the empty-state check and drop.
LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
DO $inert$
DECLARE
 installer oid := (SELECT oid FROM pg_roles WHERE rolname=current_user);
 candidate oid[];
 ns oid := to_regnamespace('tw_attachment_http_private');
 registry oid := to_regclass('tw_attachment_http_private.registry');
BEGIN
 SELECT array_agg(oid ORDER BY oid) INTO candidate FROM pg_roles
 WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner');
 IF coalesce(cardinality(candidate),0)<>6 OR EXISTS (
  SELECT 1 FROM pg_roles WHERE oid=ANY(candidate)
  AND (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls)
 ) THEN RAISE EXCEPTION 'Unexpected machine role attributes'; END IF;
 -- PostgreSQL 16+ can give a non-superuser role creator an administrative
 -- membership automatically. Only the reviewed installer can be its member.
 -- Actual creator memberships and admin/set/inherit options need private review.
 IF EXISTS (SELECT 1 FROM pg_auth_members m
   WHERE m.member=ANY(candidate)
   OR (m.roleid=ANY(candidate) AND m.member<>installer)
 ) THEN RAISE EXCEPTION 'Unexpected candidate role membership'; END IF;
 IF ns IS NULL OR registry IS NULL OR NOT EXISTS(
   SELECT 1 FROM pg_namespace WHERE oid=ns AND nspowner=installer
 ) OR NOT EXISTS (
   SELECT 1 FROM pg_class WHERE oid=registry AND relnamespace=ns
    AND relowner=installer AND relkind='r' AND relrowsecurity
    AND NOT relforcerowsecurity
 ) THEN RAISE EXCEPTION 'Unexpected registry or namespace ownership'; END IF;
 IF EXISTS(SELECT 1 FROM pg_namespace n CROSS JOIN LATERAL
  aclexplode(coalesce(n.nspacl,acldefault('n',n.nspowner))) a
  WHERE n.oid=ns AND a.grantee<>installer)
 OR EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL
  aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a
  WHERE c.oid=registry AND a.grantee<>installer)
 OR EXISTS(SELECT 1 FROM pg_attribute c CROSS JOIN LATERAL aclexplode(c.attacl) a
  WHERE c.attrelid=registry AND a.grantee<>installer)
 THEN RAISE EXCEPTION 'Unexpected direct registry or schema grant'; END IF;
 IF EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=registry)
 OR EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid=registry AND NOT tgisinternal)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 THEN RAISE EXCEPTION 'Registry must be empty without added policies or triggers'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE (n.nspname='public' AND left(p.proname,19)='tw_attachment_http_')
   OR (n.nspname='tw_identity' AND p.proname='attachment_http_claims_match')
   OR n.oid=ns)
 THEN RAISE EXCEPTION 'Machine function installation is outside this phase'; END IF;
END $inert$;
-- Explicit RESTRICT only; no DROP OWNED, REASSIGN OWNED, CASCADE or blanket
-- revocation. New dependencies elsewhere cause transaction failure.
DROP TABLE tw_attachment_http_private.registry RESTRICT;
DROP SCHEMA tw_attachment_http_private RESTRICT;
DROP ROLE tw_attachment_http_hook_owner;
DROP ROLE tw_attachment_http_guard_owner;
DROP ROLE tw_attachment_http_cleanup_owner;
DROP ROLE tw_attachment_http_owner;
DROP ROLE tw_attachment_http_cleanup;
DROP ROLE tw_attachment_http_transfer;
ROLLBACK;
