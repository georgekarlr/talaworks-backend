-- Included only in the disposable race preparation transaction.
-- Preserve the original rollback-only run separately.
DO $guard$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'fixture'
 OR current_setting('listen_addresses')<>'' OR to_regnamespace('pilot_quota_race') IS NOT NULL
 OR (SELECT count(*) FROM tw_identity.organizations)<>2
 OR (SELECT count(*) FROM tw_identity.database_case_completion_v1)<>1
 THEN RAISE EXCEPTION 'Expected isolated quota regression checkpoint'; END IF;
END $guard$;
CREATE SCHEMA pilot_quota_race;
REVOKE ALL ON SCHEMA pilot_quota_race FROM PUBLIC,anon,authenticated;
CREATE TABLE pilot_quota_race.state(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 org_id uuid NOT NULL, first_group uuid NOT NULL, second_group uuid NOT NULL,
 invoice_id uuid NOT NULL, offset_bytes bigint NOT NULL DEFAULT 0
);
DO $setup$
DECLARE
 owner_id uuid:='49800000-0000-4000-8000-000000000001';
 first_applicant uuid:='49800000-0000-4000-8000-000000000002';
 second_applicant uuid:='49800000-0000-4000-8000-000000000003';
 owner_claim text:=jsonb_build_object('sub',owner_id,'session_id','49900000-0000-4000-8000-000000000001')::text;
 org uuid; groups uuid[]:='{}'; g uuid; r jsonb; i int;
 inv uuid:='49d00000-0000-4000-8000-000000000001';
BEGIN
 EXECUTE 'SET LOCAL ROLE authenticated';
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 org:=(public.tw_c2_create_org('Quota race organization')->>'organizationId')::uuid;
 FOR i IN 1..2 LOOP
  r:=public.tw_c3_group_directory_create(org,'Quota race group '||i,gen_random_uuid());
  g:=(r->>'groupId')::uuid; groups:=array_append(groups,g);
  r:=public.tw_c3_group_intake_command(org,g,(r->>'revision')::int,'update_intake',
   '{"instructions":"seed","metadataFields":[{"id":"49a00000-0000-4000-8000-000000000002","label":"Reference","type":"short_text","required":true}]}'::jsonb);
  r:=public.tw_c3_group_intake_command(org,g,(r->>'revision')::int,'update_eligibility',
   jsonb_build_object('mode','allowlist','applicantPrincipalIds',jsonb_build_array(first_applicant,second_applicant),'confirmScopeChange',true));
  r:=public.tw_d1_publish_rules(org,g,(r->>'revision')::int,'concurrent');
  PERFORM public.tw_d1_set_intake(org,g,(r->>'revision')::int,'open',true);
 END LOOP;
 EXECUTE 'RESET ROLE';
 PERFORM pg_temp.assert_pilot_meter(org);
 INSERT INTO tw_billing_private.organization_invoices VALUES(inv,org,0,0,now()-interval '1 hour',now()+interval '1 hour','USD',2900,'race-fixture-ref');
 INSERT INTO tw_billing_private.organization_entitlement VALUES(org,inv);
 INSERT INTO tw_billing_private.organization_payment_receipts VALUES(inv,'race-fixture-checkout','race-fixture-ref','USD',2900);
 INSERT INTO tw_billing_private.organization_checkout_binding VALUES(inv,'race-fixture-checkout','race-fixture-ref');
 -- Direct enrollment state only in fixture; actual enrollment guard separate.
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=0,enforcement_enabled=true WHERE org_id=org;
 INSERT INTO pilot_quota_race.state(org_id,first_group,second_group,invoice_id) VALUES(org,groups[1],groups[2],inv);
END $setup$;
