-- Disposable socket-only rehearsal of the observed helper and reviewed ACL correction.
\set ON_ERROR_STOP on
BEGIN;
DO $fixture_guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR to_regprocedure('public.rls_auto_enable()') IS NOT NULL
 OR EXISTS(SELECT 1 FROM pg_event_trigger WHERE evtname='ensure_rls') THEN
  RAISE EXCEPTION 'Private event-trigger fixture required';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN;END IF;
 -- initdb -U fixture does not implicitly create a postgres role.
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='postgres') THEN
  CREATE ROLE postgres NOLOGIN NOSUPERUSER INHERIT;
 END IF;
END $fixture_guard$;
-- This superuser capability is only needed to create the disposable event trigger,
-- not to apply the production REVOKE. The enclosing transaction rolls it back.
ALTER ROLE postgres SUPERUSER INHERIT;
CREATE ROLE pilot_rls_creator NOLOGIN NOINHERIT NOSUPERUSER;
GRANT USAGE,CREATE ON SCHEMA public TO pilot_rls_creator;
GRANT USAGE,CREATE ON SCHEMA public TO postgres;
GRANT USAGE ON SCHEMA tw_identity TO postgres;
-- The helper must have table-owner rights to enable RLS. This fixture-only
-- membership models DDL by a creator whose tables the helper may administer.
-- It does not grant the creator any of the administrator's privileges.
GRANT pilot_rls_creator TO postgres WITH INHERIT TRUE, SET FALSE, ADMIN FALSE;
ALTER TABLE tw_identity.data_intake_gate OWNER TO postgres;
SET LOCAL SESSION AUTHORIZATION postgres;
DO $close_fixture$
DECLARE k text;
BEGIN
 FOR k IN SELECT attname FROM pg_attribute WHERE attrelid='tw_identity.data_intake_gate'::regclass AND attnum>0 AND NOT attisdropped AND attname~'enabled$' LOOP
  EXECUTE format('UPDATE tw_identity.data_intake_gate SET %I=false',k);
 END LOOP;
END $close_fixture$;
CREATE OR REPLACE FUNCTION public.rls_auto_enable()
 RETURNS event_trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        SELECT c.relname INTO tbl FROM pg_catalog.pg_class c WHERE c.oid = cmd.objid;
        EXECUTE format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$function$;
GRANT EXECUTE ON FUNCTION public.rls_auto_enable() TO PUBLIC,anon,authenticated,service_role;
CREATE EVENT TRIGGER ensure_rls ON ddl_command_end WHEN TAG IN ('CREATE TABLE','CREATE TABLE AS','SELECT INTO') EXECUTE FUNCTION public.rls_auto_enable();
RESET SESSION AUTHORIZATION;
ALTER ROLE postgres NOSUPERUSER;
SET LOCAL SESSION AUTHORIZATION postgres;
DO $admin_boundary$
BEGIN
 IF (SELECT rolsuper FROM pg_roles WHERE rolname=current_user)
 OR current_user<>'postgres' OR session_user<>'postgres' THEN
  RAISE EXCEPTION 'Expected nonsuperuser migration owner';END IF;
END $admin_boundary$;
-- Deliberately permuted arrays model the observed collation disagreement.
-- Exact matching must be independent of order and fail for missing, extra,
-- duplicate and NULL inventories. The included candidate uses the same
-- bidirectional containment and cardinality condition.
DO $acl_set$
DECLARE expected text[]:=ARRAY['service_role','authenticated','postgres','PUBLIC','anon']; trial text[];
BEGIN
 trial:=ARRAY['PUBLIC','anon','authenticated','postgres','service_role'];
 IF (trial @> expected AND trial <@ expected AND cardinality(trial)=cardinality(expected)) IS NOT TRUE
 THEN RAISE EXCEPTION 'Equivalent unordered ACL rejected';END IF;
 FOR trial IN SELECT a FROM (VALUES
  (ARRAY['PUBLIC','anon','authenticated','postgres']),
  (ARRAY['PUBLIC','anon','authenticated','postgres','service_role','extra']),
  (ARRAY['PUBLIC','anon','authenticated','postgres','postgres']),
  (ARRAY['PUBLIC','anon','authenticated','postgres',NULL]::text[]),
  (NULL::text[])
 ) AS samples(a) LOOP
  IF (trial @> expected AND trial <@ expected AND cardinality(trial)=cardinality(expected)) IS TRUE
  THEN RAISE EXCEPTION 'Incorrect ACL set accepted';END IF;
 END LOOP;
 RAISE NOTICE 'PASS exact ACL membership independent of ordering';
END $acl_set$;
\ir ../../docs/sql/review-event-trigger-acl-phase-49e1.sql
DO $after$
BEGIN
 IF has_function_privilege('pilot_rls_creator','public.rls_auto_enable()','EXECUTE') THEN RAISE EXCEPTION 'Ordinary creator retained public execute';END IF;
END $after$;
RESET SESSION AUTHORIZATION;
SET LOCAL ROLE pilot_rls_creator;
CREATE TABLE public.pilot_rls_regular(id integer);
CREATE TABLE public.pilot_rls_as AS SELECT 1 AS id;
SELECT 1 AS id INTO public.pilot_rls_into;
RESET ROLE;
DO $verify$
BEGIN
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public'
 AND c.relname IN ('pilot_rls_regular','pilot_rls_as','pilot_rls_into') AND c.relrowsecurity)<>3 THEN
  RAISE EXCEPTION 'Automatic RLS no longer works after execute revoke';END IF;
 IF has_function_privilege('anon','public.rls_auto_enable()','EXECUTE') OR has_function_privilege('authenticated','public.rls_auto_enable()','EXECUTE') THEN
  RAISE EXCEPTION 'Browser role still has execute';END IF;
 RAISE NOTICE 'PASS event helper ACL correction preserves automatic RLS for three DDL forms';
END $verify$;
ROLLBACK;
