-- Follows the storage cases. All accounts, groups, dates and byte sizes are synthetic.
CREATE TRIGGER enrollment BEFORE INSERT OR UPDATE OF enforcement_enabled,policy_mode
 ON pg_temp.organization_database_quota_v1 FOR EACH ROW EXECUTE FUNCTION pg_temp.guard_data_only_quota_activation_v2();

DO $capacity$
DECLARE org uuid:=gen_random_uuid(); owner_id uuid:=gen_random_uuid(); first_staff uuid:=gen_random_uuid();
 second_staff uuid:=gen_random_uuid(); inv uuid:=gen_random_uuid(); other uuid:=gen_random_uuid();
 dest uuid:=gen_random_uuid(); other_dest uuid:=gen_random_uuid(); at_time timestamptz:='2027-01-01 00:00Z';
 summary jsonb; expected jsonb; meter jsonb;
BEGIN
 PERFORM set_config('test.at',at_time::text,true);
 PERFORM set_config('test.actor',owner_id::text,true);
 INSERT INTO pg_temp.organizations VALUES(org,owner_id,'active'),(other,second_staff,'active');
 INSERT INTO pg_temp.memberships(org_id,principal_id,status,joined_at) VALUES
 (org,owner_id,'active',at_time),(org,first_staff,'active',at_time),(org,second_staff,'active',at_time+interval '1 day'),
 (other,second_staff,'active',at_time);
 INSERT INTO pg_temp.organization_database_quota_v1(org_id,additional_gb) VALUES(org,0),(other,0);
 BEGIN
  UPDATE pg_temp.organization_database_quota_v1 SET enforcement_enabled=true WHERE org_id=other;
  RAISE EXCEPTION 'Unpaid quota enrollment';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO pg_temp.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,additional_database_gb,managed_storage_tb,
 period_start,period_end,interval_months,payable_currency,payable_minor,approved_quote_reference,merchant_reference,created_at)
 VALUES(inv,org,owner_id,gen_random_uuid(),2,0,0,at_time,at_time+interval '12 months',12,'PHP',2311200,'test-capacity','test',at_time);
 PERFORM pg_temp.bind_approved_checkout(inv,'test','cs_capacity');
 PERFORM pg_temp.apply_confirmed_payment_v4(inv,'test','pay_capacity','cs_capacity','evt_capacity',2311200,'PHP',at_time);
 PERFORM set_config('test.at','2027-02-01 00:00Z',true);
 PERFORM pg_temp.extension_fixture(org,owner_id,gen_random_uuid(),2,0,'capacitydb',154080);
 PERFORM set_config('test.at','2027-03-01 00:00Z',true);
 PERFORM pg_temp.extension_fixture(org,owner_id,gen_random_uuid(),0,1,'capacitytb',770400);

 -- Only seated employees get totals. Only the owner gets dates, seat order and usage.
 expected:='{"access":"active","fileBytes":1001000000000,"databaseBytes":3000000000}'::jsonb;
 summary:=pg_temp.subscription_summary_v1(org,owner_id);
 IF NOT (summary @> expected) OR summary->>'staffSeats' IS DISTINCT FROM '1'
  OR (summary->>'expiresAt')::timestamptz IS DISTINCT FROM at_time+interval '1 year'
  OR pg_temp.subscription_summary_v1(org,first_staff) IS DISTINCT FROM expected
  OR pg_temp.subscription_summary_v1(org,second_staff) IS DISTINCT FROM '{"access":"seat_required"}'::jsonb
 THEN RAISE EXCEPTION 'Role or capacity mismatch'; END IF;
 INSERT INTO pg_temp.seat_preferences_v1 VALUES(org,ARRAY[second_staff],1);
 IF pg_temp.subscription_summary_v1(org,second_staff) IS DISTINCT FROM expected
  OR pg_temp.access_v1(org,first_staff) IS DISTINCT FROM 'seat_required'
  OR pg_temp.access_v1(other,second_staff) IS DISTINCT FROM 'unsubscribed'
  OR pg_temp.access_v1(other,owner_id) IS NOT NULL
 THEN RAISE EXCEPTION 'Seat transfer or organization scope'; END IF;
 PERFORM set_config('test.actor',second_staff::text,true);
 BEGIN
  PERFORM pg_temp.organization_database_capacity_v1(org);
  RAISE EXCEPTION 'Staff could read owner usage';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM pg_temp.annual_payment_status_v1(org);
  RAISE EXCEPTION 'Staff could read owner schedule';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE pg_temp.memberships SET status='revoked' WHERE org_id=org AND principal_id=second_staff;
 IF pg_temp.access_v1(org,second_staff) IS NOT NULL OR pg_temp.subscription_summary_v1(org,first_staff) IS DISTINCT FROM expected
 THEN RAISE EXCEPTION 'Revoked member retained access or blocked seat reuse'; END IF;
 PERFORM set_config('test.actor',owner_id::text,true);

 -- Two groups share one database. Reservations count even before enrollment.
 INSERT INTO pg_temp.groups(org_id,bytes) VALUES(org,1800000000),(org,1100000000);
 UPDATE pg_temp.organization_database_quota_v1 SET reserved_bytes=100000001 WHERE org_id=org;
 BEGIN
  UPDATE pg_temp.organization_database_quota_v1 SET enforcement_enabled=true WHERE org_id=org;
  RAISE EXCEPTION 'Enrollment accepted one byte over';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE pg_temp.organization_database_quota_v1 SET reserved_bytes=100000000,enforcement_enabled=true WHERE org_id=org;
 meter:=pg_temp.organization_database_capacity_v1(org);
 IF NOT (meter @> '{"usedBytes":2900000000,"reservedBytes":100000000,"availableBytes":0,"limitBytes":3000000000,"enforcementEnabled":true}'::jsonb)
  OR EXISTS(SELECT FROM pg_temp.organization_database_quota_v1 WHERE org_id=other AND (enforcement_enabled OR used_bytes<>0))
 THEN RAISE EXCEPTION 'Shared allowance does not reconcile'; END IF;
 BEGIN
  INSERT INTO pg_temp.groups(org_id,bytes) VALUES(org,1);
  RAISE EXCEPTION 'Reserved bytes ignored';
 EXCEPTION WHEN check_violation THEN NULL; END;

 -- Exercise the managed file admission predicate independently from any transfer.
 INSERT INTO pg_temp.attachment_destinations VALUES
 (dest,org,'talaworks_managed',600000000000),(other_dest,org,'talaworks_managed',401000000000),
 (gen_random_uuid(),other,'talaworks_managed',123);
 PERFORM pg_temp.require_paid_file_allocation_v3(org,0,dest);
 BEGIN
  UPDATE pg_temp.attachment_destinations SET quota_bytes=quota_bytes+1 WHERE id=other_dest;
  PERFORM pg_temp.require_paid_file_allocation_v3(org,0,dest);
  RAISE EXCEPTION 'Managed file allocation one byte over';
 EXCEPTION WHEN check_violation THEN NULL; END;
 PERFORM set_config('test.at','2027-12-31 23:59:59.999999Z',true);
 IF pg_temp.subscription_summary_v1(org,first_staff) IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Premature lock'; END IF;
 PERFORM set_config('test.at','2028-01-01 00:00Z',true);
 meter:=pg_temp.organization_database_capacity_v1(org);
 IF NOT (meter @> '{"usedBytes":2900000000,"reservedBytes":100000000,"availableBytes":null,"limitBytes":null,"includedGb":null,"additionalGb":null,"extensionMonthlyCents":null,"enforcementEnabled":true}'::jsonb)
  OR pg_temp.subscription_summary_v1(org,first_staff) IS DISTINCT FROM '{"access":"expired"}'::jsonb
  OR pg_temp.access_v1(org,owner_id) IS DISTINCT FROM 'expired'
  OR jsonb_array_length(pg_temp.annual_payment_status_v1(org)->'storageExtensions') IS DISTINCT FROM 2
 THEN RAISE EXCEPTION 'Expired capacity or membership'; END IF;
 BEGIN
  PERFORM pg_temp.require_paid_file_allocation_v3(org,0,dest);
  RAISE EXCEPTION 'File admission after expiration';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  INSERT INTO pg_temp.groups(org_id,bytes) VALUES(org,1);
  RAISE EXCEPTION 'Record admission after expiration';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $capacity$;
select 'passed' as isolated_organization_capacity;
rollback;
