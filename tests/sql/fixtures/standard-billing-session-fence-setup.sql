-- Additional disposable-only authorization fence after the fixed 83-source setup.
-- No hosted migration. No UPDATE/DELETE grants on Auth or application role changes.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin'
 OR current_database()<>'postgres' OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR current_setting('listen_addresses')<>'' OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolsuper)
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='supabase_auth_admin' AND NOT (rolcanlogin OR rolsuper OR rolbypassrls))
 OR to_regnamespace('tw_billing_review_fixture_api') IS NULL
 OR to_regnamespace('tw_billing_session_fixture') IS NOT NULL
 OR (SELECT count(*) FROM auth.users)<>3 OR (SELECT count(*) FROM auth.sessions)<>1
 OR (SELECT count(*) FROM tw_billing_private.billing_accounts)<>1
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable session fence required'; END IF;
END $guard$;
-- Use the already synthetic Auth table owner for the row-lock operation.
-- The billing installer receives only EXECUTE, not Auth mutation privileges.
CREATE SCHEMA tw_billing_session_fixture AUTHORIZATION supabase_auth_admin;
REVOKE ALL ON SCHEMA tw_billing_session_fixture FROM PUBLIC;
SET LOCAL ROLE supabase_auth_admin;
CREATE FUNCTION tw_billing_session_fixture.lock_current_session() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE claims jsonb;
BEGIN
 IF session_user<>'supabase_admin' OR current_setting('role',true) IS DISTINCT FROM 'tw_billing_review_fixture'
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR current_setting('transaction_isolation')<>'serializable'
 THEN RAISE EXCEPTION 'Synthetic billing session fence only' USING ERRCODE='42501'; END IF;
 claims:=current_setting('request.jwt.claims',true)::jsonb;
 IF claims->>'role' IS DISTINCT FROM 'authenticated' OR claims->'is_anonymous' IS DISTINCT FROM 'false'::jsonb
 THEN RAISE EXCEPTION 'Verified session required' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM auth.sessions s JOIN auth.users u ON u.id=s.user_id
 WHERE s.id::text=claims->>'session_id' AND u.id::text=claims->>'sub'
 AND u.email IS NOT NULL AND u.email_confirmed_at IS NOT NULL AND NOT u.is_anonymous
 AND u.deleted_at IS NULL AND (u.banned_until IS NULL OR u.banned_until<clock_timestamp())
 AND s.created_at IS NOT NULL AND (s.not_after IS NULL OR s.not_after>clock_timestamp())
 FOR SHARE OF s,u;
 IF NOT FOUND THEN RAISE EXCEPTION 'Verified session required' USING ERRCODE='42501'; END IF;
END $body$;
REVOKE ALL ON FUNCTION tw_billing_session_fixture.lock_current_session() FROM PUBLIC,anon,authenticated,service_role,authenticator,tw_billing_review_fixture;
GRANT USAGE ON SCHEMA tw_billing_session_fixture TO postgres;
GRANT EXECUTE ON FUNCTION tw_billing_session_fixture.lock_current_session() TO postgres;
RESET ROLE;
SET LOCAL ROLE postgres;
CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.guard() RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $body$
BEGIN
 IF session_user<>'supabase_admin' OR current_setting('role',true) IS DISTINCT FROM 'tw_billing_review_fixture'
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR current_setting('transaction_isolation')<>'serializable'
 THEN RAISE EXCEPTION 'Synthetic billing boundary only' USING ERRCODE='42501'; END IF;
 PERFORM tw_billing_session_fixture.lock_current_session();
END $body$;
RESET ROLE;
DO $acl$
DECLARE ns oid:='tw_billing_session_fixture'::regnamespace; f oid:='tw_billing_session_fixture.lock_current_session()'::regprocedure; own oid:=(SELECT oid FROM pg_roles WHERE rolname='supabase_auth_admin'); installer oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres');
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
 OR (SELECT count(*) FROM pg_proc WHERE pronamespace=ns)<>1
 OR EXISTS(SELECT 1 FROM pg_namespace n CROSS JOIN LATERAL aclexplode(coalesce(n.nspacl,acldefault('n',n.nspowner))) a WHERE n.oid=ns AND (a.grantee NOT IN (own,installer) OR a.grantor<>own OR (a.grantee=installer AND (a.privilege_type<>'USAGE' OR a.is_grantable))))
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee NOT IN (own,installer) OR a.grantor<>own OR (a.grantee=installer AND (a.privilege_type<>'EXECUTE' OR a.is_grantable))))
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','supabase_auth_admin','pg_read_all_data','pg_write_all_data') AND (has_schema_privilege(r.oid,ns,'USAGE,CREATE') OR has_function_privilege(r.oid,f,'EXECUTE')))
 OR has_table_privilege('postgres','auth.sessions','INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
 OR has_any_column_privilege('postgres','auth.sessions','INSERT,UPDATE')
 OR has_table_privilege('postgres','auth.users','INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
 OR has_any_column_privilege('postgres','auth.users','INSERT,UPDATE')
 OR has_function_privilege('tw_billing_review_fixture',f,'EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid OR r.oid=m.member WHERE r.rolname='tw_billing_review_fixture')
 THEN RAISE EXCEPTION 'Synthetic session fence exposed unexpected privileges'; END IF;
END $acl$;
COMMIT;
