-- Scratch-only identity eligibility experiment. Deliberately conservative:
-- principal and Auth changes advance every revision in the single-org fixture.
-- Not a scalable or approved hosted authorization design.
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
 OR to_regnamespace('tw_billing_session_fixture') IS NULL
 OR to_regnamespace('tw_billing_staff_fixture') IS NULL
 OR (SELECT count(*) FROM auth.users)<>3 OR (SELECT count(*) FROM auth.sessions)<>1
 OR (SELECT count(*) FROM tw_billing_private.billing_accounts)<>1
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable identity eligibility fence required'; END IF;
END $guard$;

SET LOCAL ROLE postgres;
CREATE FUNCTION tw_billing_staff_fixture.bump_identity() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
BEGIN
 IF current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR session_user<>'supabase_admin'
 OR TG_OP<>'UPDATE' OR NOT ((TG_TABLE_SCHEMA='auth' AND TG_TABLE_NAME='users') OR (TG_TABLE_SCHEMA='tw_identity' AND TG_TABLE_NAME='principals'))
 THEN RAISE EXCEPTION 'Synthetic identity revision only' USING ERRCODE='42501'; END IF;
 UPDATE tw_billing_staff_fixture.revision SET revision=revision+1;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic revision missing' USING ERRCODE='42501'; END IF;
 RETURN NULL;
END $body$;
REVOKE ALL ON FUNCTION tw_billing_staff_fixture.bump_identity() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE TRIGGER tw_billing_fixture_principal_revision
 AFTER UPDATE OF state ON tw_identity.principals
 FOR EACH ROW WHEN (OLD.state IS DISTINCT FROM NEW.state)
 EXECUTE FUNCTION tw_billing_staff_fixture.bump_identity();
RESET ROLE;
-- The synthetic bootstrap installs the Auth trigger without granting the
-- billing installer Auth write/trigger privileges or Auth owner billing access.
CREATE TRIGGER tw_billing_fixture_auth_revision
 AFTER UPDATE OF email,email_confirmed_at,is_anonymous,deleted_at,banned_until ON auth.users
 FOR EACH ROW WHEN (OLD.email IS DISTINCT FROM NEW.email OR OLD.email_confirmed_at IS DISTINCT FROM NEW.email_confirmed_at OR OLD.is_anonymous IS DISTINCT FROM NEW.is_anonymous OR OLD.deleted_at IS DISTINCT FROM NEW.deleted_at OR OLD.banned_until IS DISTINCT FROM NEW.banned_until)
 EXECUTE FUNCTION tw_billing_staff_fixture.bump_identity();
DO $verify$
DECLARE f oid:='tw_billing_staff_fixture.bump_identity()'::regprocedure; own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres');
BEGIN
 IF (SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal AND tgfoid=f AND tgenabled='O'
 AND ((tgrelid='tw_identity.principals'::regclass AND tgname='tw_billing_fixture_principal_revision')
 OR (tgrelid='auth.users'::regclass AND tgname='tw_billing_fixture_auth_revision')))<>2
 OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee<>own OR a.grantor<>own))
 OR has_table_privilege('postgres','auth.users','INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
 OR has_any_column_privilege('postgres','auth.users','INSERT,UPDATE')
 OR has_schema_privilege('supabase_auth_admin','tw_billing_staff_fixture','USAGE,CREATE')
 OR has_function_privilege('supabase_auth_admin',f,'EXECUTE')
 OR has_schema_privilege('tw_billing_review_fixture','tw_billing_staff_fixture','USAGE,CREATE')
 OR has_function_privilege('tw_billing_review_fixture',f,'EXECUTE')
 OR (SELECT count(*) FROM tw_billing_staff_fixture.revision WHERE revision=0)<>1
 THEN RAISE EXCEPTION 'Synthetic identity eligibility fence mismatch'; END IF;
END $verify$;
COMMIT;
