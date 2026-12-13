-- Committed synthetic rows only in a private disposable cluster; destroyed on exit.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin'
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.organizations) OR EXISTS(SELECT 1 FROM tw_billing_private.billing_accounts)
 THEN RAISE EXCEPTION 'Empty isolated concurrency review required'; END IF;
END $guard$;
INSERT INTO auth.users(id,email,email_confirmed_at)
VALUES ('00000000-0000-4000-8000-000000000001','parallel-a@example.invalid',now()),
 ('00000000-0000-4000-8000-000000000002','parallel-b@example.invalid',now()),
 ('00000000-0000-4000-8000-000000000003','parallel-c@example.invalid',now());
INSERT INTO auth.sessions(id,user_id) VALUES('00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000001');
SET LOCAL ROLE postgres;
INSERT INTO tw_identity.principals(id) SELECT id FROM auth.users;
INSERT INTO tw_identity.organizations(id,name,owner_id) VALUES('00000000-0000-4000-8000-000000000011','Parallel review','00000000-0000-4000-8000-000000000001');
INSERT INTO tw_identity.memberships(org_id,principal_id) SELECT '00000000-0000-4000-8000-000000000011',id FROM auth.users;
INSERT INTO tw_identity.groups(id,org_id,name,owner_id,status) VALUES('00000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000011','Parallel group','00000000-0000-4000-8000-000000000001','active');
INSERT INTO tw_identity.group_grants(org_id,group_id,principal_id,preset) VALUES
 ('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000001','Owner'),
 ('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000002','Viewer');
INSERT INTO tw_billing_private.billing_accounts(id,org_id,payer_principal_id) VALUES('00000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000001');
INSERT INTO tw_billing_private.contract_snapshots(id,org_id,account_id,pricing_version,review_reference) VALUES('00000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000031','2026.12-standard-v1',gen_random_uuid());
INSERT INTO tw_billing_private.group_allocations(org_id,account_id,group_id,review_reference) VALUES('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000021',gen_random_uuid());
RESET ROLE;
COMMIT;
