-- Scratch-only test. No actual accounts, payments, or entitlements persist.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin'
 OR current_database()<>'postgres' OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolsuper)
 OR EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.organizations)
 OR EXISTS(SELECT 1 FROM tw_billing_private.billing_accounts)
 THEN RAISE EXCEPTION 'Synthetic empty billing fixture required'; END IF;
END $guard$;
INSERT INTO auth.users(id,email) VALUES
 ('00000000-0000-4000-8000-000000000001','billing-review-a@example.invalid'),
 ('00000000-0000-4000-8000-000000000002','billing-review-b@example.invalid');
SET LOCAL ROLE postgres;
DO $tests$
DECLARE
 a uuid:='00000000-0000-4000-8000-000000000001';
 b uuid:='00000000-0000-4000-8000-000000000002';
 o1 uuid:='00000000-0000-4000-8000-000000000011';
 o2 uuid:='00000000-0000-4000-8000-000000000012';
 acct1 uuid:='00000000-0000-4000-8000-000000000021';
 acct2 uuid:='00000000-0000-4000-8000-000000000022';
 contract1 uuid:='00000000-0000-4000-8000-000000000031';
 q uuid:='00000000-0000-4000-8000-000000000041';
 req uuid:='00000000-0000-4000-8000-000000000051';
 now_at timestamptz:=clock_timestamp();
 row_quote tw_billing_private.quote_drafts%ROWTYPE;
BEGIN
 INSERT INTO tw_identity.principals(id) VALUES(a),(b);
 INSERT INTO tw_identity.organizations(id,name,owner_id) VALUES(o1,'Synthetic A',a),(o2,'Synthetic B',b);
 INSERT INTO tw_identity.memberships(org_id,principal_id) VALUES(o1,a),(o2,b);
 INSERT INTO tw_billing_private.billing_accounts(id,org_id,payer_principal_id) VALUES(acct1,o1,a),(acct2,o2,b);
 BEGIN
  INSERT INTO tw_billing_private.billing_accounts(org_id,payer_principal_id) VALUES(o1,b);
  RAISE EXCEPTION 'Cross-organization payer accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 INSERT INTO tw_billing_private.contract_snapshots(id,org_id,account_id,pricing_version,review_reference) VALUES(contract1,o1,acct1,'2026.12-standard-v1',gen_random_uuid());
 BEGIN
  INSERT INTO tw_billing_private.contract_snapshots(org_id,account_id,pricing_version,review_reference) VALUES(o2,acct1,'2026.12-standard-v1',gen_random_uuid());
  RAISE EXCEPTION 'Cross-organization account accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 INSERT INTO tw_billing_private.quote_drafts(id,org_id,account_id,contract_id,pricing_version,request_id,billable_members,additional_database_gb,managed_storage_tb,billing_interval,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months,created_at,expires_at)
 VALUES(q,o1,acct1,contract1,'2026.12-standard-v1',req,10,5,1,'annual',2900,1,100,1,100,1000,12,now_at,now_at+interval '1 hour')
 RETURNING * INTO row_quote;
 IF (row_quote.additional_members_cents,row_quote.database_cents,row_quote.storage_cents,row_quote.monthly_total_cents,row_quote.interval_total_cents)
 IS DISTINCT FROM (900::bigint,500::bigint,1000::bigint,5300::bigint,63600::bigint) THEN RAISE EXCEPTION 'Quote arithmetic mismatch'; END IF;
 BEGIN
  INSERT INTO tw_billing_private.quote_drafts(org_id,account_id,contract_id,pricing_version,request_id,billable_members,additional_database_gb,managed_storage_tb,billing_interval,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months,created_at,expires_at)
  VALUES(o1,acct1,contract1,'2026.12-standard-v1',gen_random_uuid(),10,5,1,'annual',2900,1,100,1,99,1000,12,now_at,now_at+interval '1 hour');
  RAISE EXCEPTION 'Rate drift accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  INSERT INTO tw_billing_private.quote_drafts(org_id,account_id,contract_id,pricing_version,request_id,billable_members,additional_database_gb,managed_storage_tb,billing_interval,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months,created_at,expires_at)
  VALUES(o1,acct1,contract1,'2026.12-standard-v1',req,10,5,1,'annual',2900,1,100,1,100,1000,12,now_at,now_at+interval '1 hour');
  RAISE EXCEPTION 'Duplicate request accepted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  INSERT INTO tw_billing_private.invoice_drafts(org_id,account_id,quote_id,request_id) VALUES(o2,acct2,q,gen_random_uuid());
  RAISE EXCEPTION 'Cross-organization invoice accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 INSERT INTO tw_billing_private.invoice_drafts(org_id,account_id,quote_id,request_id) VALUES(o1,acct1,q,gen_random_uuid());
 BEGIN
  INSERT INTO tw_billing_private.invoice_drafts(org_id,account_id,quote_id,request_id) VALUES(o1,acct1,q,gen_random_uuid());
  RAISE EXCEPTION 'Duplicate invoice accepted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  UPDATE tw_billing_private.standard_price_versions SET database_gb_cents=200;
  RAISE EXCEPTION 'Historical price mutation accepted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN
  UPDATE tw_billing_private.invoice_drafts SET state='paid';
  RAISE EXCEPTION 'Payment activation accepted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN
  DELETE FROM tw_billing_private.quote_drafts WHERE id=q;
  RAISE EXCEPTION 'Historical quote deletion accepted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN
  TRUNCATE tw_billing_private.invoice_drafts;
  RAISE EXCEPTION 'Historical truncate accepted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 IF EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','authenticator','supabase_auth_admin') AND (has_schema_privilege(r.oid,'tw_billing_private','USAGE,CREATE') OR has_table_privilege(r.oid,'tw_billing_private.quote_drafts','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') OR has_function_privilege(r.oid,'tw_billing_private.reject_revision()','EXECUTE')))
 THEN RAISE EXCEPTION 'External billing ACL exposed'; END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 THEN RAISE EXCEPTION 'Review activated storage or workflow'; END IF;
END $tests$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $denied$
BEGIN
 BEGIN
  PERFORM 1 FROM tw_billing_private.quote_drafts;
  RAISE EXCEPTION 'Authenticated role read private billing drafts';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $denied$;
RESET ROLE;
ROLLBACK;
-- Confirm the rollback removed every synthetic row, not merely the quote.
DO $after$
BEGIN
 IF EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.principals) OR EXISTS(SELECT 1 FROM tw_identity.organizations)
 OR EXISTS(SELECT 1 FROM tw_identity.memberships)
 OR EXISTS(SELECT 1 FROM tw_billing_private.billing_accounts)
 OR EXISTS(SELECT 1 FROM tw_billing_private.contract_snapshots)
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts)
 OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR (SELECT count(*) FROM tw_billing_private.standard_price_versions)<>1
 THEN RAISE EXCEPTION 'Synthetic billing rollback failed'; END IF;
END $after$;
