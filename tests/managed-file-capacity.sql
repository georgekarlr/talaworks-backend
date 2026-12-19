-- Synthetic groups and logical byte reservations only. No provider requests.
INSERT INTO pg_temp.data_intake_gate VALUES(true,true,true,false);
CREATE FUNCTION pg_temp.stage_fixture(o uuid,g uuid,d uuid,b bigint)
RETURNS void LANGUAGE sql AS $test$
 SELECT pg_temp.stage_managed_group_v1(o,g,d,'fixture','private-fixture',b,2,1000,4,2000)
$test$;
CREATE TRIGGER destination_update BEFORE UPDATE ON pg_temp.attachment_destinations
 FOR EACH ROW EXECUTE FUNCTION pg_temp.guard_byos_destination();
CREATE TRIGGER destination_accounting AFTER UPDATE ON pg_temp.attachment_destinations
 FOR EACH ROW EXECUTE FUNCTION pg_temp.account_database_quota_v1();
DO $managed$
DECLARE org uuid:='aedf2001-22aa-4a22-9828-000000000001'; dest uuid:='aedf2001-22aa-4a22-9828-000000000002';
 other uuid:=gen_random_uuid(); who uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid();
 group1 uuid:=gen_random_uuid(); group2 uuid:=gen_random_uuid(); extra uuid:=gen_random_uuid();
 inv uuid:=gen_random_uuid(); start_at timestamptz:='2027-01-01 00:00Z'; meter jsonb; before_check jsonb;
BEGIN
 PERFORM set_config('test.actor',who::text,true);
 PERFORM set_config('test.at',start_at::text,true);
 INSERT INTO pg_temp.organizations VALUES(org,who,'active'),(other,staff,'active');
 INSERT INTO pg_temp.memberships(org_id,principal_id,status) VALUES(org,who,'active'),(org,staff,'active'),(other,staff,'active');
 INSERT INTO pg_temp.organization_database_quota_v1(org_id,additional_gb) VALUES(org,0),(other,0);
 INSERT INTO pg_temp.groups(id,org_id,bytes,status) VALUES(group1,org,0,'active'),(group2,org,0,'paused'),(extra,other,0,'active');
 BEGIN
  PERFORM pg_temp.stage_fixture(org,group1,dest,600000000);
  RAISE EXCEPTION 'Unpaid group';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 meter:=pg_temp.org_detail(org)->'managedFiles';
 IF meter IS NULL OR NOT meter @> '{"activeGroups":1,"pausedGroups":1,"limitBytes":null,"filePolicy":false,"assignedGroups":0}'::jsonb
 THEN RAISE EXCEPTION 'Unpaid summary';END IF;
 INSERT INTO pg_temp.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,additional_database_gb,managed_storage_tb,
 period_start,period_end,interval_months,payable_currency,payable_minor,approved_quote_reference,merchant_reference,created_at)
 VALUES(inv,org,who,gen_random_uuid(),2,0,0,start_at,start_at+interval '12 months',12,'PHP',2311200,'managed-test','test',start_at);
 PERFORM pg_temp.bind_approved_checkout(inv,'test','cs_managed');
 PERFORM pg_temp.apply_confirmed_payment_v4(inv,'test','pay_managed','cs_managed','evt_managed',2311200,'PHP',start_at);
 BEGIN
  PERFORM pg_temp.stage_fixture(org,group2,dest,600000000);
  RAISE EXCEPTION 'Paused group';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN
  PERFORM pg_temp.stage_fixture(org,extra,dest,600000000);
  RAISE EXCEPTION 'Wrong group';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN
  UPDATE pg_temp.data_intake_gate SET attachment_transfers_enabled=true;
  PERFORM pg_temp.stage_fixture(org,group1,dest,600000000);
  RAISE EXCEPTION 'Live file service';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM pg_temp.stage_fixture(org,group1,dest,600000000);
 -- Expected fingerprint from the production TypeScript destination adapter.
 IF (SELECT fingerprint FROM pg_temp.managed_destination_bindings WHERE destination_id=dest)
  IS DISTINCT FROM 'f0a67af39602de6c74e6a05193004e222cc4d4a64d1487cf13691e29f3ca30b4'
  OR NOT EXISTS(SELECT FROM pg_temp.attachment_destinations WHERE id=dest AND NOT enabled AND verified_at IS NULL)
 THEN RAISE EXCEPTION 'Incorrect binding or activation';END IF;
 BEGIN
  PERFORM pg_temp.stage_fixture(org,group1,gen_random_uuid(),200000000);
  RAISE EXCEPTION 'Duplicate group';
 EXCEPTION WHEN unique_violation THEN NULL;END;
 UPDATE pg_temp.groups SET status='active' WHERE id=group2;
 BEGIN
  PERFORM pg_temp.stage_fixture(org,group2,gen_random_uuid(),400000001);
  RAISE EXCEPTION 'Disabled allocation ignored';
 EXCEPTION WHEN check_violation THEN NULL;END;
 PERFORM pg_temp.stage_fixture(org,group2,gen_random_uuid(),400000000);
 BEGIN
  PERFORM pg_temp.managed_preflight_v1(org,group1,dest);
  RAISE EXCEPTION 'Missing file enforcement';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM pg_temp.enable_paid_file_quota_v3(org);
 BEGIN
  PERFORM pg_temp.activate_managed_group_v1(org,group1,dest,NULL);
  RAISE EXCEPTION 'Unchecked activation';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;

 before_check:=pg_temp.managed_preflight_v1(org,group1,dest);
 IF pg_temp.managed_preflight_v1(org,group1,dest,before_check,false) IS DISTINCT FROM '{"enabled":false,"recorded":false}'::jsonb
  OR EXISTS(SELECT FROM pg_temp.attachment_destinations WHERE id=dest AND verified_at IS NOT NULL)
 THEN RAISE EXCEPTION 'Dry run changed destination'; END IF;
 BEGIN
  PERFORM pg_temp.managed_preflight_v1(org,group2,dest);
  RAISE EXCEPTION 'Wrong group';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE pg_temp.attachment_destinations SET quota_bytes=quota_bytes-1 WHERE id=dest;
  PERFORM pg_temp.managed_preflight_v1(org,group1,dest,before_check,true);
  RAISE EXCEPTION 'Changed quota';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
  PERFORM set_config('test.at',(start_at+interval '91 seconds')::text,true);
  PERFORM pg_temp.managed_preflight_v1(org,group1,dest,before_check,true);
  RAISE EXCEPTION 'Stale evidence';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
  INSERT INTO pg_temp.storage_attempts_v2(destination_id) VALUES(dest);
  PERFORM pg_temp.managed_preflight_v1(org,group1,dest,before_check,true);
  RAISE EXCEPTION 'Transfer history';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE pg_temp.data_intake_gate SET attachment_transfers_enabled=true;
  PERFORM pg_temp.managed_preflight_v1(org,group1,dest,before_check,true);
  RAISE EXCEPTION 'Live transfers';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM set_config('test.at','2028-01-01 00:00Z',true);
  PERFORM pg_temp.managed_preflight_v1(org,group1,dest);
  RAISE EXCEPTION 'Expired term';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 meter:=pg_temp.managed_preflight_v1(org,group1,dest,before_check,true);
 IF meter IS DISTINCT FROM '{"enabled":false,"recorded":true}'::jsonb
  OR NOT EXISTS(SELECT FROM pg_temp.attachment_destinations WHERE id=dest AND NOT enabled AND verified_at=start_at)
 THEN RAISE EXCEPTION 'Recording changed access'; END IF;
 -- Only group grants allow drill-down. Unrelated groups cannot be inferred by name.
 UPDATE pg_temp.groups SET name='Team A',owner_id=who WHERE id=group1;
 UPDATE pg_temp.groups SET name='Team B',owner_id=who WHERE id=group2;
 INSERT INTO pg_temp.group_grants VALUES(org,group1,who,'Owner'),(org,group2,who,'Viewer');
 before_check:=pg_temp.activate_managed_group_v1(org,group1,dest,NULL);
 IF pg_temp.runtime_destination_registered(dest) THEN RAISE EXCEPTION 'Snapshot enabled access';END IF;
 BEGIN
  UPDATE pg_temp.data_intake_gate SET attachment_transfers_enabled=true;
  PERFORM pg_temp.activate_managed_group_v1(org,group1,dest,before_check);
  RAISE EXCEPTION 'Live service activated';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE pg_temp.groups SET status='paused' WHERE id=group1;
  PERFORM pg_temp.activate_managed_group_v1(org,group1,dest,before_check);
  RAISE EXCEPTION 'Changed group activated';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM set_config('test.at',(start_at+interval '91 seconds')::text,true);
  PERFORM pg_temp.activate_managed_group_v1(org,group1,dest,before_check);
  RAISE EXCEPTION 'Expired evidence activated';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
  UPDATE pg_temp.storage_attempt_budget_v2 SET max_held_bytes=1;
  PERFORM pg_temp.activate_managed_group_v1(org,group1,dest,before_check);
  RAISE EXCEPTION 'Insufficient budget';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM pg_temp.activate_managed_group_v1(org,group1,dest,before_check||jsonb_build_object('fingerprint',repeat('0',64)));
  RAISE EXCEPTION 'Stale binding activated';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 meter:=pg_temp.activate_managed_group_v1(org,group1,dest,before_check);
 IF meter IS DISTINCT FROM '{"enabled":true,"recorded":true}'::jsonb OR NOT pg_temp.runtime_destination_registered(dest)
  OR EXISTS(SELECT FROM pg_temp.data_intake_gate WHERE attachment_transfers_enabled)
 THEN RAISE EXCEPTION 'Activation did not isolate the destination';END IF;
 meter:=pg_temp.owner_managed_files_v1(org);
 IF meter->>'verifiedGroups' IS DISTINCT FROM '1' OR meter->'groups' IS DISTINCT FROM jsonb_build_array(
  jsonb_build_object('groupId',group1,'name','Team A','status','active','stage','activated',
    'allocatedBytes','600000000','chargedBytes','0'))
 THEN RAISE EXCEPTION 'Incorrect owner group projection';END IF;
 BEGIN
  PERFORM pg_temp.activate_managed_group_v1(org,group1,dest,before_check);
  RAISE EXCEPTION 'Activation replay';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM pg_temp.suspend_managed_group_v1(org,group2,dest);
  RAISE EXCEPTION 'Suspension wrong group';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('test.at','2028-01-01 00:00Z',true);
 IF pg_temp.owner_managed_files_v1(org)?'groups' THEN RAISE EXCEPTION 'Expired directory leak';END IF;
 PERFORM pg_temp.suspend_managed_group_v1(org,group1,dest);
 PERFORM pg_temp.suspend_managed_group_v1(org,group1,dest);
 IF pg_temp.runtime_destination_registered(dest) OR NOT EXISTS(
   SELECT FROM pg_temp.attachment_destinations WHERE id=dest AND quota_bytes=600000000 AND verified_at IS NOT NULL)
 THEN RAISE EXCEPTION 'Suspension lost the allocation';END IF;
 PERFORM set_config('test.at',start_at::text,true);
 UPDATE pg_temp.groups SET status='paused' WHERE id=group1;
 INSERT INTO pg_temp.attachment_destinations(id,org_id,group_id,mode,quota_bytes)
 VALUES(extra,org,group2,'byos',50000),(gen_random_uuid(),other,extra,'talaworks_managed',90000);
 INSERT INTO pg_temp.attachment_reservations VALUES(org,dest,40,NULL),(org,dest,100,start_at),(org,extra,100,NULL);
 INSERT INTO pg_temp.approval_output_reservations VALUES(dest,20,NULL),(dest,80,start_at);
 BEGIN
  PERFORM pg_temp.managed_preflight_v1(org,group1,dest);
  RAISE EXCEPTION 'Reservation history';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 meter:=pg_temp.org_detail(org)->'managedFiles';
 IF meter IS NULL OR meter->'groups' IS DISTINCT FROM jsonb_build_array(
   jsonb_build_object('groupId',group1,'name','Team A','status','paused','stage','checked',
    'allocatedBytes','600000000','chargedBytes','60'))
 OR (meter-'groups') IS DISTINCT FROM jsonb_build_object('organizationId',org,'limitBytes',1000000000,
 'chargedBytes','60','allocatedBytes','1000000000','verifiedGroups',0,'filePolicy',true,'assignedGroups',1,'activeGroups',1,'pausedGroups',1)
 THEN RAISE EXCEPTION 'Owner totals';END IF;
 PERFORM set_config('test.actor',staff::text,true);
 IF pg_temp.org_detail(org)?'managedFiles' THEN RAISE EXCEPTION 'Staff received owner summary';END IF;
 BEGIN
  PERFORM pg_temp.owner_managed_files_v1(org);
  RAISE EXCEPTION 'Staff read owner totals';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('test.actor',who::text,true);
 PERFORM set_config('test.at','2028-01-01 00:00Z',true);
 IF NOT (pg_temp.owner_managed_files_v1(org) @> '{"limitBytes":null,"allocatedBytes":"1000000000","chargedBytes":"60"}'::jsonb)
 THEN RAISE EXCEPTION 'Expiration totals';END IF;
END $managed$;
select 'passed' as isolated_managed_file_capacity;
rollback;
