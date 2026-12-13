-- Disposable review only. Extend existing per-organization revision fence
-- to membership status and sponsored group status changes. Auth eligibility,
-- principal state, allocation lifecycle and other write paths remain unreviewed.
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
 THEN RAISE EXCEPTION 'Fixed disposable staff eligibility fence required'; END IF;
END $guard$;

SET LOCAL ROLE postgres;
CREATE TRIGGER tw_billing_fixture_member_revision
 AFTER UPDATE OF status ON tw_identity.memberships
 FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
 EXECUTE FUNCTION tw_billing_staff_fixture.bump();
CREATE TRIGGER tw_billing_fixture_group_revision
 AFTER UPDATE OF status ON tw_identity.groups
 FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
 EXECUTE FUNCTION tw_billing_staff_fixture.bump();
RESET ROLE;
DO $verify$
DECLARE f oid:='tw_billing_staff_fixture.bump()'::regprocedure; own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres');
BEGIN
 IF (SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal AND tgfoid=f AND tgenabled='O'
 AND ((tgrelid='tw_identity.group_grants'::regclass AND tgname='tw_billing_fixture_staff_revision')
 OR (tgrelid='tw_identity.memberships'::regclass AND tgname='tw_billing_fixture_member_revision')
 OR (tgrelid='tw_identity.groups'::regclass AND tgname='tw_billing_fixture_group_revision')))<>3
 OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee<>own OR a.grantor<>own))
 OR has_schema_privilege('tw_billing_review_fixture','tw_billing_staff_fixture','USAGE,CREATE')
 OR has_function_privilege('tw_billing_review_fixture',f,'EXECUTE')
 OR has_table_privilege('tw_billing_review_fixture','tw_billing_staff_fixture.revision','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 OR (SELECT count(*) FROM tw_billing_staff_fixture.revision WHERE revision=0)<>1
 THEN RAISE EXCEPTION 'Synthetic eligibility fence mismatch'; END IF;
END $verify$;
COMMIT;
