-- Disposable allocation insertion fence only. Existing allocation immutability
-- stays intact; no withdrawal, transfer, sponsorship consent or live entitlement.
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
 THEN RAISE EXCEPTION 'Fixed disposable allocation fence required'; END IF;
END $guard$;

SET LOCAL ROLE postgres;
CREATE TRIGGER tw_billing_fixture_allocation_revision
 AFTER INSERT ON tw_billing_private.group_allocations
 FOR EACH ROW EXECUTE FUNCTION tw_billing_staff_fixture.bump();
-- A second unallocated synthetic group has the same eligible staff as the
-- existing group. Allocating it changes group evidence but not the staff count.
INSERT INTO tw_identity.groups(id,org_id,name,owner_id,status)
 VALUES('00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000011','Allocation review group','00000000-0000-4000-8000-000000000001','active');
INSERT INTO tw_identity.group_grants(org_id,group_id,principal_id,preset) VALUES
 ('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000001','Owner'),
 ('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000002','Viewer');
RESET ROLE;
DO $verify$
DECLARE t oid:='tw_billing_private.group_allocations'::regclass; f oid:='tw_billing_staff_fixture.bump()'::regprocedure;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid=t AND tgfoid=f AND tgname='tw_billing_fixture_allocation_revision' AND tgenabled='O' AND NOT tgisinternal)
 OR (SELECT count(*) FROM pg_trigger WHERE tgrelid=t AND tgname IN ('immutable_row','immutable_truncate') AND tgenabled='O')<>2
 OR has_table_privilege('tw_billing_review_fixture',t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 OR has_function_privilege('tw_billing_review_fixture',f,'EXECUTE')
 OR (SELECT count(*) FROM tw_billing_private.group_allocations)<>1
 OR (SELECT count(*) FROM tw_billing_staff_fixture.revision WHERE revision=2)<>1
 THEN RAISE EXCEPTION 'Synthetic allocation fence mismatch'; END IF;
END $verify$;
COMMIT;
