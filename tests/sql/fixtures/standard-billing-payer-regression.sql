-- Scratch-only serializable payer and non-payable quote review.
BEGIN ISOLATION LEVEL SERIALIZABLE;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin'
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.organizations) OR EXISTS(SELECT 1 FROM tw_billing_private.billing_accounts)
 THEN RAISE EXCEPTION 'Empty isolated payer review required'; END IF;
END $guard$;
INSERT INTO auth.users(id,email,email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000000'||n)::uuid,'payer-review-'||n||'@example.invalid',now() FROM generate_series(1,7) n;
INSERT INTO auth.sessions(id,user_id)
SELECT ('00000000-0000-4000-8000-00000000010'||n)::uuid,id FROM auth.users CROSS JOIN LATERAL (SELECT right(id::text,1) AS n) x;
SET LOCAL ROLE postgres;
DO $tests$
DECLARE
 a uuid:='00000000-0000-4000-8000-000000000001'; b uuid:='00000000-0000-4000-8000-000000000002';
 c uuid:='00000000-0000-4000-8000-000000000003'; d uuid:='00000000-0000-4000-8000-000000000004';
 e uuid:='00000000-0000-4000-8000-000000000005'; f uuid:='00000000-0000-4000-8000-000000000006';
 g uuid:='00000000-0000-4000-8000-000000000007';
 o1 uuid:='00000000-0000-4000-8000-000000000011'; o2 uuid:='00000000-0000-4000-8000-000000000012';
 g1 uuid:='00000000-0000-4000-8000-000000000021'; g2 uuid:='00000000-0000-4000-8000-000000000022'; g3 uuid:='00000000-0000-4000-8000-000000000023'; g4 uuid:='00000000-0000-4000-8000-000000000024';
 acct uuid:='00000000-0000-4000-8000-000000000031'; acct2 uuid:='00000000-0000-4000-8000-000000000032';
 contract uuid:='00000000-0000-4000-8000-000000000041';
 req uuid:='00000000-0000-4000-8000-000000000051'; confirm_req uuid:='00000000-0000-4000-8000-000000000052';
 q uuid; i uuid; old_q uuid; s record; price tw_billing_private.quote_drafts%ROWTYPE; claims text;
BEGIN
 INSERT INTO tw_identity.principals(id) VALUES(a),(b),(c),(d),(e),(f),(g);
 INSERT INTO tw_identity.organizations(id,name,owner_id) VALUES(o1,'Synthetic payer organization',a),(o2,'Other organization',f);
 INSERT INTO tw_identity.memberships(org_id,principal_id,status) VALUES(o1,a,'active'),(o1,b,'active'),(o1,c,'active'),(o1,d,'revoked'),(o1,e,'active'),(o1,g,'active'),(o2,f,'active');
 INSERT INTO tw_identity.groups(id,org_id,name,owner_id,status) VALUES(g1,o1,'Sponsored one',b,'active'),(g2,o1,'Sponsored two',b,'paused'),(g3,o1,'Not sponsored',g,'active'),(g4,o2,'Other group',f,'active');
 INSERT INTO tw_identity.group_grants(org_id,group_id,principal_id,preset) VALUES(o1,g1,b,'Owner'),(o1,g2,b,'Owner'),(o1,g1,c,'Processor'),(o1,g2,c,'Viewer'),(o1,g1,d,'Viewer'),(o1,g3,g,'Owner'),(o2,g4,f,'Owner');
 INSERT INTO tw_billing_private.billing_accounts(id,org_id,payer_principal_id) VALUES(acct,o1,a),(acct2,o2,f);
 INSERT INTO tw_billing_private.contract_snapshots(id,org_id,account_id,pricing_version,review_reference) VALUES(contract,o1,acct,'2026.12-standard-v1',gen_random_uuid());
 INSERT INTO tw_billing_private.group_allocations(org_id,account_id,group_id,review_reference) VALUES(o1,acct,g1,gen_random_uuid()),(o1,acct,g2,gen_random_uuid());
 BEGIN
  INSERT INTO tw_billing_private.group_allocations(org_id,account_id,group_id,review_reference) VALUES(o1,acct,g4,gen_random_uuid());
  RAISE EXCEPTION 'Cross organization group accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  INSERT INTO tw_billing_private.group_allocations(org_id,account_id,group_id,review_reference) VALUES(o1,acct,g1,gen_random_uuid());
  RAISE EXCEPTION 'Duplicate allocation accepted';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 claims:=jsonb_build_object('sub',a,'session_id','00000000-0000-4000-8000-000000000101','is_anonymous',false,'role','authenticated')::text;
 PERFORM set_config('request.jwt.claims',claims,true); PERFORM set_config('request.jwt.claim',claims,true);
 SELECT * INTO STRICT s FROM tw_billing_private.current_billing_scope(o1,acct);
 IF s.group_ids IS DISTINCT FROM ARRAY[g1,g2] OR s.staff_ids IS DISTINCT FROM ARRAY[b,c] THEN RAISE EXCEPTION 'Distinct staff accounting mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.group_grants WHERE principal_id=a) THEN RAISE EXCEPTION 'Payer gained content grant'; END IF;
 q:=tw_billing_private.create_review_quote(o1,acct,contract,req,5,1,'annual');
 SELECT * INTO STRICT price FROM tw_billing_private.quote_drafts WHERE id=q;
 IF (price.billable_members,price.monthly_total_cents,price.interval_total_cents) IS DISTINCT FROM (2,4500::bigint,54000::bigint) THEN RAISE EXCEPTION 'Authoritative quote total mismatch'; END IF;
 IF tw_billing_private.create_review_quote(o1,acct,contract,req,5,1,'annual') IS DISTINCT FROM q THEN RAISE EXCEPTION 'Quote replay created another row'; END IF;
 BEGIN
  PERFORM tw_billing_private.create_review_quote(o1,acct,contract,req,6,1,'annual');
  RAISE EXCEPTION 'Changed quote replay accepted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN
  PERFORM tw_billing_private.confirm_review_invoice(o1,acct,q,confirm_req,false);
  RAISE EXCEPTION 'Missing confirmation accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 -- Same count but changed member identities must invalidate the quote.
 DELETE FROM tw_identity.group_grants WHERE org_id=o1 AND principal_id=c;
 INSERT INTO tw_identity.group_grants(org_id,group_id,principal_id,preset) VALUES(o1,g1,e,'Processor');
 BEGIN
  PERFORM tw_billing_private.confirm_review_invoice(o1,acct,q,confirm_req,true);
  RAISE EXCEPTION 'Changed same-count staff scope accepted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 DELETE FROM tw_identity.group_grants WHERE org_id=o1 AND principal_id=e;
 INSERT INTO tw_identity.group_grants(org_id,group_id,principal_id,preset) VALUES(o1,g1,c,'Processor'),(o1,g2,c,'Viewer');
 i:=tw_billing_private.confirm_review_invoice(o1,acct,q,confirm_req,true);
 IF tw_billing_private.confirm_review_invoice(o1,acct,q,confirm_req,true) IS DISTINCT FROM i THEN RAISE EXCEPTION 'Invoice replay created another row'; END IF;
 BEGIN
  PERFORM tw_billing_private.confirm_review_invoice(o1,acct,q,gen_random_uuid(),true);
  RAISE EXCEPTION 'Different request confirmed same quote';
 EXCEPTION WHEN check_violation THEN NULL; END;
 -- Construct an expired historical draft privately to exercise the time boundary.
 INSERT INTO tw_billing_private.quote_drafts(org_id,account_id,contract_id,pricing_version,request_id,billable_members,additional_database_gb,managed_storage_tb,billing_interval,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months,created_at,expires_at)
 SELECT org_id,account_id,contract_id,pricing_version,gen_random_uuid(),billable_members,additional_database_gb,managed_storage_tb,billing_interval,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months,clock_timestamp()-interval '1 hour',clock_timestamp()-interval '30 minutes'
 FROM tw_billing_private.quote_drafts WHERE id=q RETURNING id INTO old_q;
 INSERT INTO tw_billing_private.quote_scope_evidence VALUES(o1,acct,old_q,ARRAY[g1,g2],ARRAY[b,c]);
 BEGIN
  PERFORM tw_billing_private.confirm_review_invoice(o1,acct,old_q,gen_random_uuid(),true);
  RAISE EXCEPTION 'Expired quote accepted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN
  PERFORM tw_billing_private.current_billing_scope(o2,acct2);
  RAISE EXCEPTION 'Other payer account accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',b,'session_id','00000000-0000-4000-8000-000000000102','role','authenticated','is_anonymous',false)::text,true);
 PERFORM set_config('request.jwt.claim',current_setting('request.jwt.claims'),true);
 BEGIN
  PERFORM tw_billing_private.current_billing_scope(o1,acct);
  RAISE EXCEPTION 'Group owner without payer reference accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'session_id','00000000-0000-4000-8000-000000000102','role','authenticated','is_anonymous',false)::text,true);
 PERFORM set_config('request.jwt.claim',current_setting('request.jwt.claims'),true);
 BEGIN
  PERFORM tw_billing_private.current_billing_scope(o1,acct);
  RAISE EXCEPTION 'Mismatched session accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',claims,true); PERFORM set_config('request.jwt.claim',claims,true);
 UPDATE tw_identity.memberships SET status='revoked' WHERE org_id=o1 AND principal_id=a;
 BEGIN
  PERFORM tw_billing_private.current_billing_scope(o1,acct);
  RAISE EXCEPTION 'Revoked payer accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT count(*) FROM tw_billing_private.invoice_drafts)<>1 OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts WHERE state<>'review-draft')
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g0 CROSS JOIN LATERAL jsonb_each(to_jsonb(g0)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 THEN RAISE EXCEPTION 'Unexpected billing or workflow state'; END IF;
END $tests$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $denied$
BEGIN
 BEGIN
  PERFORM tw_billing_private.current_billing_scope('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000031');
  RAISE EXCEPTION 'Application role invoked private payer routine';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $denied$;
RESET ROLE;
ROLLBACK;
DO $after$
BEGIN
 IF EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.principals) OR EXISTS(SELECT 1 FROM tw_identity.organizations)
 OR EXISTS(SELECT 1 FROM tw_identity.memberships) OR EXISTS(SELECT 1 FROM tw_identity.groups) OR EXISTS(SELECT 1 FROM tw_identity.group_grants)
 OR EXISTS(SELECT 1 FROM tw_billing_private.billing_accounts) OR EXISTS(SELECT 1 FROM tw_billing_private.contract_snapshots)
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_billing_private.group_allocations) OR EXISTS(SELECT 1 FROM tw_billing_private.quote_scope_evidence)
 OR (SELECT count(*) FROM tw_billing_private.standard_price_versions)<>1
 THEN RAISE EXCEPTION 'Payer review rollback incomplete'; END IF;
END $after$;
