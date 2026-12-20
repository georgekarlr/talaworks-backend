-- Test harness supplies pg_temp copies, a synthetic actor and empty local tables.
DO $verify$
DECLARE org uuid:=gen_random_uuid(); who uuid:=gen_random_uuid(); inv uuid:=gen_random_uuid(); c jsonb; cid uuid;
 paid timestamptz:=date_trunc('second',clock_timestamp()); st jsonb; seat_count int; capacity bigint; db bigint; end_time timestamptz;
BEGIN
 PERFORM set_config('test.actor',who::text,true);
 INSERT INTO pg_temp.organizations VALUES(org,who,'active');
 INSERT INTO pg_temp.memberships VALUES(org,who,'active');
 INSERT INTO pg_temp.organization_database_quota_v1 VALUES(org,0);
 INSERT INTO pg_temp.annual_php_prices_v1 VALUES(1,2234160,77040,77040,770400);
 INSERT INTO pg_temp.annual_reviews_v1 VALUES(org,who,1,9,5,1,1);
 st:=pg_temp.annual_payment_status_v1(org);
 IF st->'receipts'<>'[]'::jsonb OR st->>'pending' IS NOT NULL THEN RAISE EXCEPTION 'Initial status';END IF;
 BEGIN PERFORM pg_temp.annual_checkout_step_v1('claim',org,who,1,2,inv,'test',null,null);RAISE EXCEPTION 'Stale price';EXCEPTION WHEN serialization_failure THEN NULL;END;
 BEGIN PERFORM pg_temp.annual_checkout_step_v1('claim',org,who,0,1,inv,'test',null,null);RAISE EXCEPTION 'Stale plan';EXCEPTION WHEN serialization_failure THEN NULL;END;
 BEGIN PERFORM pg_temp.annual_checkout_step_v1('claim',org,gen_random_uuid(),1,1,inv,'test',null,null);RAISE EXCEPTION 'Wrong owner';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 c:=pg_temp.annual_checkout_step_v1('claim',org,who,1,1,inv,'test',null,null);
 cid:=(c->>'claimId')::uuid;
 IF c->>'payableMinor' IS DISTINCT FROM '4083120' OR pg_temp.annual_payment_status_v1(org)#>>'{pending,state}' IS DISTINCT FROM 'checking' THEN RAISE EXCEPTION 'Claim'; END IF;
 st:=pg_temp.annual_payment_status_v1(org)->'pending';
 IF st IS DISTINCT FROM jsonb_build_object('state','checking','amount',4083120,'started',
    (SELECT started FROM pg_temp.annual_checkout_claims_v1 WHERE invoice_id=inv),
    'plan',jsonb_build_object('staffSeats',9,'databaseGb',5,'fileTb',1))
 THEN RAISE EXCEPTION 'Unexpected pending plan or private metadata'; END IF;
 BEGIN
  PERFORM set_config('test.actor',gen_random_uuid()::text,true);
  PERFORM pg_temp.annual_payment_status_v1(org);
  RAISE EXCEPTION 'Foreign account read a pending package';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM pg_temp.annual_checkout_step_v1('claim',org,who,1,1,gen_random_uuid(),'test',null,null);RAISE EXCEPTION 'Duplicate';EXCEPTION WHEN unique_violation THEN NULL;END;
 BEGIN PERFORM pg_temp.annual_checkout_step_v1('resume',org,who,1,1,inv,'test',null,null);RAISE EXCEPTION 'Missing checkout';EXCEPTION WHEN serialization_failure THEN NULL;END;
 PERFORM pg_temp.annual_checkout_step_v1('observe',org,who,1,1,inv,'test',cid,'cs_test');
 BEGIN PERFORM pg_temp.annual_checkout_step_v1('finish',org,who,1,1,inv,'test',cid,'cs_other');RAISE EXCEPTION 'Wrong binding';EXCEPTION WHEN serialization_failure THEN NULL;END;
 PERFORM pg_temp.annual_checkout_step_v1('finish',org,who,1,1,inv,'test',cid,'cs_test');
 IF EXISTS(SELECT 1 FROM pg_temp.annual_term_v1(org)) OR pg_temp.annual_payment_status_v1(org)#>>'{pending,state}' IS DISTINCT FROM 'pending' THEN RAISE EXCEPTION 'Premature access';END IF;
 INSERT INTO pg_temp.annual_php_prices_v1 VALUES(2,1,2,3,4);
 -- Revert the simulated edit before the renewal suite reuses this fixture.
 BEGIN
  UPDATE pg_temp.annual_reviews_v1 SET revision=revision+1,staff=0,extra_db=1,extra_tb=3,price_version=2 WHERE org_id=org;
  IF pg_temp.annual_payment_status_v1(org)->'pending' IS DISTINCT FROM (st||'{"state":"pending"}'::jsonb)
  THEN RAISE EXCEPTION 'Saved estimate or price changes rewrote the pending package'; END IF;
  RAISE EXCEPTION SQLSTATE 'ZX001';
 EXCEPTION WHEN SQLSTATE 'ZX001' THEN NULL; END;
 IF pg_temp.annual_checkout_step_v1('resume',org,who,1,1,inv,'test',null,null)->>'payableMinor' IS DISTINCT FROM '4083120' THEN RAISE EXCEPTION 'Repriced'; END IF;
 -- One statement drives the isolated harness. Anchor provider seconds just before its stable clock.
 UPDATE pg_temp.annual_checkout_claims_v1 SET started=statement_timestamp()-interval '5 seconds';
 paid:=date_trunc('second',statement_timestamp()-interval '2 seconds');
 BEGIN PERFORM pg_temp.settle_annual_checkout_v1(inv,'test','pay_test','cs_test','evt_test',4083121,'PHP',paid);RAISE EXCEPTION 'Wrong amount';EXCEPTION WHEN no_data_found THEN NULL;END;
 UPDATE pg_temp.memberships SET status='revoked';
 BEGIN PERFORM pg_temp.settle_annual_checkout_v1(inv,'test','pay_test','cs_test','evt_test',4083120,'PHP',paid);RAISE EXCEPTION 'Revoked';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 UPDATE pg_temp.memberships SET status='active';
 IF EXISTS(SELECT 1 FROM pg_temp.organization_invoices) THEN RAISE EXCEPTION 'Unexpected invoice';END IF;
 FOR j IN 1..2 LOOP PERFORM pg_temp.settle_annual_checkout_v1(inv,'test','pay_test','cs_test','evt_test',4083120,'PHP',paid);END LOOP;
 BEGIN PERFORM pg_temp.settle_annual_checkout_v1(inv,'test','pay_other','cs_test','evt_test',4083120,'PHP',paid);RAISE EXCEPTION 'Payment conflict';EXCEPTION WHEN serialization_failure THEN NULL;END;
 st:=pg_temp.annual_payment_status_v1(org);
 IF jsonb_array_length(st->'receipts')<>1 OR st->>'pending' IS NOT NULL OR st#>>'{receipts,0,amount}' IS DISTINCT FROM '4083120'
 OR (SELECT additional_gb FROM pg_temp.organization_database_quota_v1)<>5 THEN RAISE EXCEPTION 'Receipts';END IF;
 SELECT * INTO STRICT end_time,seat_count,capacity,db FROM pg_temp.annual_term_v1(org);
 IF end_time<>paid+interval '12 months' OR seat_count<>9 OR capacity<>1001000000000 OR db<>6000000000 THEN RAISE EXCEPTION 'Wrong term';END IF;
 PERFORM set_config('test.actor',gen_random_uuid()::text,true);
 BEGIN PERFORM pg_temp.annual_payment_status_v1(org);RAISE EXCEPTION 'Owner disclosure';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $verify$;
select 'passed' as isolated_annual_checkout;
rollback;
