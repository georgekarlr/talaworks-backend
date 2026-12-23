-- Continue in the isolated transaction after the first confirmed yearly term.
DO $renewals$
DECLARE org uuid; who uuid; member uuid:=gen_random_uuid(); first_id uuid; new_id uuid; first_start timestamptz;
 first_end timestamptz; expected_end timestamptz; c jsonb; cid uuid; paid timestamptz; ref text;
BEGIN
 SELECT org_id,payer_id,invoice_id,period_start,period_end INTO STRICT org,who,first_id,first_start,first_end FROM pg_temp.organization_invoices;
 PERFORM set_config('test.actor',who::text,true);
 INSERT INTO pg_temp.memberships VALUES(org,member,'active');
 UPDATE pg_temp.annual_reviews_v1 SET revision=2,price_version=2,staff=8;
 BEGIN
  PERFORM pg_temp.annual_checkout_step_v1('claim',org,who,2,2,gen_random_uuid(),'test',null,null);
  RAISE EXCEPTION 'Changed package accepted';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 UPDATE pg_temp.annual_reviews_v1 SET staff=9;
 expected_end:=first_end;
 FOR j IN 1..2 LOOP
  new_id:=gen_random_uuid(); ref:='renew'||j;
  c:=pg_temp.annual_checkout_step_v1('claim',org,who,2,2,new_id,'test',null,null);
  cid:=(c->>'claimId')::uuid;
  IF c->>'payableMinor' IS DISTINCT FROM '38' THEN RAISE EXCEPTION 'Renewal used wrong catalog'; END IF;
  PERFORM pg_temp.annual_checkout_step_v1('observe',org,who,2,2,new_id,'test',cid,'cs_'||ref);
  PERFORM pg_temp.annual_checkout_step_v1('finish',org,who,2,2,new_id,'test',cid,'cs_'||ref);
  IF (SELECT ends_at FROM pg_temp.annual_term_v1(org)) IS DISTINCT FROM expected_end THEN RAISE EXCEPTION 'Pending extension'; END IF;
  UPDATE pg_temp.annual_checkout_claims_v1 SET started=statement_timestamp()-interval '2 seconds' WHERE invoice_id=new_id;
  paid:=date_trunc('second',statement_timestamp()-interval '1 second');
  FOR k IN 1..2 LOOP
   PERFORM pg_temp.settle_annual_checkout_v1(new_id,'test','pay_'||ref,'cs_'||ref,'evt_'||ref,38,'PHP',paid);
  END LOOP;
  IF (SELECT period_start FROM pg_temp.organization_invoices WHERE invoice_id=new_id) IS DISTINCT FROM expected_end
  THEN RAISE EXCEPTION 'Renewal did not start at previous end'; END IF;
  expected_end:=expected_end+interval '12 months';
  IF NOT EXISTS(SELECT 1 FROM pg_temp.annual_term_v1(org)
    WHERE ends_at=expected_end AND staff_seats=9 AND file_bytes=1001000000000 AND database_bytes=6000000000)
   OR pg_temp.paid_managed_bytes_v3(org,5) IS DISTINCT FROM 1001000000000::bigint
   OR pg_temp.paid_database_term_matches_v2(org,5) IS DISTINCT FROM false
   OR (pg_temp.current_organization_entitlement(org)->>'active')::boolean IS DISTINCT FROM true
   OR pg_temp.access_v1(org,member) IS DISTINCT FROM 'active'
   OR pg_temp.subscription_summary_v1(org,member)?'expiresAt'
   OR (pg_temp.subscription_summary_v1(org,who)->>'expiresAt')::timestamptz IS DISTINCT FROM expected_end
  THEN RAISE EXCEPTION 'Stacked coverage or scope mismatch';END IF;
 END LOOP;
 IF (SELECT count(*) FROM pg_temp.organization_payment_receipts)<>3
 OR (SELECT invoice_id FROM pg_temp.annual_coverage_v2(org,first_end-interval '1 microsecond')) IS DISTINCT FROM first_id
 OR (SELECT starts_at FROM pg_temp.annual_coverage_v2(org,first_end)) IS DISTINCT FROM first_end
 OR NOT EXISTS(SELECT 1 FROM pg_temp.annual_coverage_v2(org,expected_end-interval '1 microsecond'))
 OR EXISTS(SELECT 1 FROM pg_temp.annual_coverage_v2(org,expected_end))
 OR pg_temp.next_annual_start_v2(org,expected_end+interval '1 month',2,0,0)<>expected_end+interval '1 month'
 THEN RAISE EXCEPTION 'Duplicate receipt, date transition or restart mismatch'; END IF;
 -- Move all three synthetic terms into the past. Verify lockout and restart.
 UPDATE pg_temp.organization_invoices SET period_start=period_start-interval '5 years',period_end=period_end-interval '5 years',
 created_at=created_at-interval '5 years';
 UPDATE pg_temp.organization_payment_receipts SET paid_at=paid_at-interval '5 years';
 IF pg_temp.access_v1(org,who) IS DISTINCT FROM 'expired' OR pg_temp.access_v1(org,member) IS DISTINCT FROM 'expired'
   OR pg_temp.subscription_summary_v1(org,who)->>'expiresAt' IS NULL
   OR pg_temp.subscription_summary_v1(org,member)?'expiresAt'
   OR pg_temp.paid_managed_bytes_v3(org,5) IS NOT NULL
 THEN RAISE EXCEPTION 'Expired term allowed access';END IF;
 UPDATE pg_temp.annual_reviews_v1 SET staff=1,extra_db=2,extra_tb=0,revision=3;
 new_id:=gen_random_uuid();
 c:=pg_temp.annual_checkout_step_v1('claim',org,who,3,2,new_id,'test',null,null);
 cid:=(c->>'claimId')::uuid;
 PERFORM pg_temp.annual_checkout_step_v1('observe',org,who,3,2,new_id,'test',cid,'cs_restart');
 PERFORM pg_temp.annual_checkout_step_v1('finish',org,who,3,2,new_id,'test',cid,'cs_restart');
 UPDATE pg_temp.annual_checkout_claims_v1 SET started=statement_timestamp()-interval '2 seconds' WHERE invoice_id=new_id;
 PERFORM pg_temp.settle_annual_checkout_v1(new_id,'test','pay_restart','cs_restart','evt_restart',9,'PHP',paid);
 IF pg_temp.access_v1(org,who) IS DISTINCT FROM 'active' OR pg_temp.paid_database_term_matches_v2(org,2) IS DISTINCT FROM true
  OR (SELECT ends_at FROM pg_temp.annual_term_v1(org)) IS DISTINCT FROM paid+interval '12 months'
  OR pg_temp.paid_managed_bytes_v3(org,2) IS DISTINCT FROM 1000000000::bigint
 THEN RAISE EXCEPTION 'Restart used old term or stale quantities';END IF;
 -- Removing a binding from the temporary model must interrupt the proof chain.
 DELETE FROM pg_temp.organization_checkout_binding WHERE checkout_id='cs_restart';
 IF EXISTS(SELECT 1 FROM pg_temp.annual_term_v1(org)) THEN RAISE EXCEPTION 'Missing confirmation accepted';END IF;
END $renewals$;
select 'passed' as isolated_annual_renewals;
rollback;
