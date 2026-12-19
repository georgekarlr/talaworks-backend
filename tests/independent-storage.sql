-- Model a separate organization and clock without mutating production data.
CREATE TRIGGER meter AFTER INSERT OR UPDATE OR DELETE ON pg_temp.groups FOR EACH ROW EXECUTE FUNCTION pg_temp.account_database_quota_v1();
CREATE FUNCTION pg_temp.extension_fixture(org uuid,who uuid,ext uuid,db integer,tb integer,tag text,price bigint)
RETURNS uuid LANGUAGE plpgsql AS $fixture$
DECLARE inv uuid:=gen_random_uuid(); at_time timestamptz:=pg_temp.simulated_time();
BEGIN
 INSERT INTO pg_temp.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,
 additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,payable_currency,payable_minor,
 approved_quote_reference,merchant_reference,created_at)
 VALUES(inv,org,who,gen_random_uuid(),1,db,tb,at_time,at_time+interval '12 months',12,'PHP',price,
 'storage-v1:1:'||ext,'test',at_time);
 PERFORM pg_temp.bind_approved_checkout(inv,'test','cs_'||tag);
 FOR n IN 1..2 LOOP
  PERFORM pg_temp.apply_confirmed_payment_v4(inv,'test','pay_'||tag,'cs_'||tag,'evt_'||tag,price,'PHP',at_time);
 END LOOP;
 RETURN inv;
END $fixture$;

DO $storage$
DECLARE org uuid:=gen_random_uuid();who uuid:=gen_random_uuid();base uuid:=gen_random_uuid();db uuid:=gen_random_uuid();
 files uuid:=gen_random_uuid();other uuid:=gen_random_uuid();orig timestamptz:='2027-01-01 00:00Z';v jsonb; observed bigint;
BEGIN
 PERFORM set_config('test.actor',who::text,true);
 PERFORM set_config('test.at',orig::text,true);
 INSERT INTO pg_temp.organizations VALUES(org,who,'active');
 INSERT INTO pg_temp.memberships VALUES(org,who,'active');
 INSERT INTO pg_temp.organization_database_quota_v1(org_id,additional_gb) VALUES(org,0);
 BEGIN
  PERFORM pg_temp.extension_fixture(org,who,db,2,0,'inactive',154080);
  RAISE EXCEPTION 'Allowed an inactive organization';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO pg_temp.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,additional_database_gb,managed_storage_tb,
 period_start,period_end,interval_months,payable_currency,payable_minor,approved_quote_reference,merchant_reference,created_at)
 VALUES(base,org,who,gen_random_uuid(),1,0,0,orig,orig+interval '12 months',12,'PHP',2234160,'test-base','test',orig);
 PERFORM pg_temp.bind_approved_checkout(base,'test','cs_base');
 PERFORM pg_temp.apply_confirmed_payment_v4(base,'test','pay_base','cs_base','evt_base',2234160,'PHP',orig);
 PERFORM set_config('test.at','2027-02-01 00:00Z',true);
 BEGIN
  PERFORM pg_temp.extension_fixture(org,who,db,2,0,'wrong',1);
  RAISE EXCEPTION 'Accepted wrong price';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 PERFORM pg_temp.extension_fixture(org,who,db,2,0,'db2',154080);
 PERFORM set_config('test.at','2027-03-01 00:00Z',true);
 BEGIN
  PERFORM pg_temp.extension_fixture(org,who,db,0,1,'kind',770400);
  RAISE EXCEPTION 'Swapped extension kind';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 PERFORM pg_temp.extension_fixture(org,who,files,0,1,'tb1',770400);
 PERFORM set_config('test.at','2027-04-01 00:00Z',true);
 PERFORM pg_temp.extension_fixture(org,who,other,1,0,'db1',77040);
 PERFORM set_config('test.at','2027-05-01 00:00Z',true);
 PERFORM pg_temp.extension_fixture(org,who,files,0,1,'renewtb',770400);
 IF (SELECT count(*) FROM pg_temp.storage_terms_v1 WHERE org_id=org)<>4
 OR pg_temp.paid_managed_bytes_v3(org,0) IS DISTINCT FROM 1001000000000::bigint
 OR (SELECT database_bytes FROM pg_temp.annual_term_v1(org)) IS DISTINCT FROM 4000000000::bigint
 OR (SELECT ends_at FROM pg_temp.annual_term_v1(org)) IS DISTINCT FROM '2028-01-01 00:00Z'::timestamptz
 THEN RAISE EXCEPTION 'Coverage or replay';END IF;
 v:=pg_temp.annual_payment_status_v1(org);
 IF jsonb_array_length(v->'receipts')<>1 OR jsonb_array_length(v->'storageExtensions')<>3
 OR (v#>>'{storageExtensions,2,endsAt}')::timestamptz IS DISTINCT FROM '2029-03-01 00:00Z'::timestamptz
 THEN RAISE EXCEPTION 'Extension history';END IF;
 PERFORM set_config('test.actor',gen_random_uuid()::text,true);
 BEGIN
  PERFORM pg_temp.annual_payment_status_v1(org);
  RAISE EXCEPTION 'Other viewer';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('test.actor',who::text,true);
 PERFORM set_config('test.at','2027-06-01 00:00Z',true);
 PERFORM pg_temp.extension_fixture(org,who,gen_random_uuid(),0,1,'newtb',770400);
 PERFORM set_config('test.at','2028-01-02 00:00Z',true);
 IF EXISTS(SELECT FROM pg_temp.annual_term_v1(org)) OR pg_temp.paid_managed_bytes_v3(org,0) IS NOT NULL THEN RAISE EXCEPTION 'Extension alone opened workspace'; END IF;
 -- Restart after a gap. The original storage deadlines must survive the gap.
 orig:='2028-01-03 00:00Z';base:=gen_random_uuid();
 PERFORM set_config('test.at',orig::text,true);
 INSERT INTO pg_temp.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,additional_database_gb,managed_storage_tb,
 period_start,period_end,interval_months,payable_currency,payable_minor,approved_quote_reference,merchant_reference,created_at)
 VALUES(base,org,who,gen_random_uuid(),1,0,0,orig,orig+interval '12 months',12,'PHP',2234160,'test-restart','test',orig);
 PERFORM pg_temp.bind_approved_checkout(base,'test','cs_base2');
 PERFORM pg_temp.apply_confirmed_payment_v4(base,'test','pay_base2','cs_base2','evt_base2',2234160,'PHP',orig);
 UPDATE pg_temp.organization_database_quota_v1 SET enforcement_enabled=true WHERE org_id=org;
 INSERT INTO pg_temp.groups(org_id,bytes) VALUES(org,3500000000);
 PERFORM set_config('test.at','2028-02-01 00:00Z',true);
 v:=pg_temp.organization_database_capacity_v1(org);
 IF v->>'limitBytes' IS DISTINCT FROM '2000000000' OR v->>'availableBytes' IS DISTINCT FROM '0' OR v->>'usedBytes' IS DISTINCT FROM '3500000000'
 OR pg_temp.paid_managed_bytes_v3(org,0) IS DISTINCT FROM 2001000000000::bigint THEN RAISE EXCEPTION 'Independent expiration'; END IF;
 BEGIN
  INSERT INTO pg_temp.groups(org_id,bytes) VALUES(org,1);
  RAISE EXCEPTION 'Growth over allowance';
 EXCEPTION WHEN check_violation THEN NULL;END;
 UPDATE pg_temp.groups SET bytes=1999999999 WHERE org_id=org;
 INSERT INTO pg_temp.groups(org_id,bytes) VALUES(org,1);
 PERFORM set_config('test.at','2028-04-01 00:00Z',true);
 SELECT database_bytes INTO STRICT observed FROM pg_temp.annual_term_v1(org);
 IF observed<>1000000000 OR pg_temp.paid_managed_bytes_v3(org,0) IS DISTINCT FROM 2001000000000::bigint
 THEN RAISE EXCEPTION 'Independent deadlines'; END IF;
 PERFORM set_config('test.at','2028-06-01 00:00Z',true);
 IF (SELECT database_bytes FROM pg_temp.annual_term_v1(org)) IS DISTINCT FROM 1000000000::bigint
 OR pg_temp.paid_managed_bytes_v3(org,0) IS DISTINCT FROM 1001000000000::bigint
 THEN RAISE EXCEPTION 'File expiry affected another term'; END IF;
END $storage$;
select 'passed' as isolated_storage_tests;
rollback;
