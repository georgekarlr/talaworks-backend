-- Included only inside the parent rollback-only disposable pilot fixture.
-- Real C2/C3/D1 domain tables, exact selected later quota functions.
-- Fixture-only quota geometry and billing rows, no enrollment or provider call.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'fixture'
 OR current_setting('listen_addresses')<>'' OR EXISTS(SELECT 1 FROM tw_identity.organizations)
 OR to_regclass('tw_identity.organization_database_quota_v1') IS NOT NULL
 THEN RAISE EXCEPTION 'Fresh private pilot quota fixture required'; END IF;
END $guard$;
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO, YMD';
CREATE TABLE tw_identity.organization_database_quota_v1(
 org_id uuid PRIMARY KEY REFERENCES tw_identity.organizations(id) ON DELETE CASCADE,
 used_bytes bigint NOT NULL DEFAULT 0 CHECK(used_bytes BETWEEN 0 AND 9007199254740991),
 reserved_bytes bigint NOT NULL DEFAULT 0 CHECK(reserved_bytes BETWEEN 0 AND 9007199254740991),
 additional_gb integer CHECK(additional_gb BETWEEN 0 AND 100000),
 limit_bytes bigint GENERATED ALWAYS AS ((1::bigint+additional_gb::bigint)*1000000000::bigint) STORED,
 enforcement_enabled boolean NOT NULL DEFAULT false,
 policy_mode text NOT NULL DEFAULT 'data_only' CHECK(policy_mode IN ('data_only','files')),
 CHECK(used_bytes+reserved_bytes<=9007199254740991),
 CHECK(NOT enforcement_enabled OR additional_gb IS NOT NULL)
);
CREATE TABLE tw_identity.database_case_completion_v1(
 submission_id uuid PRIMARY KEY REFERENCES tw_identity.data_submissions(id),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 initial_bytes bigint NOT NULL CHECK(initial_bytes=32768),
 remaining_bytes bigint NOT NULL CHECK(remaining_bytes BETWEEN 0 AND initial_bytes)
);
ALTER TABLE tw_identity.organization_database_quota_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_identity.database_case_completion_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_identity.organization_database_quota_v1,tw_identity.database_case_completion_v1 FROM PUBLIC,anon,authenticated;
\i :quota_functions
REVOKE ALL ON FUNCTION tw_identity.database_quota_scope_v1(text,jsonb),tw_identity.database_quota_row_bytes_v1(jsonb),tw_identity.account_database_quota_v1(),tw_identity.file_quota_completion_v3(text,text,jsonb,jsonb,uuid,bigint),tw_identity.require_paid_file_allocation_v3(uuid,integer,uuid) FROM PUBLIC,anon,authenticated;
-- Only attach the later trigger to actual core candidate tables.
DO $install$
DECLARE tbl text;
BEGIN
 FOREACH tbl IN ARRAY ARRAY['organizations','memberships','invitations','audit','groups','group_grants','group_intake_settings','group_applicants','intake_rule_versions','data_submissions','data_case_events','data_case_workflow'] LOOP
  EXECUTE format('CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.%I FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1()',tbl);
 END LOOP;
END $install$;
-- Independent recomputation of the logical row charge; fixture helper only.
CREATE FUNCTION pg_temp.assert_pilot_meter(p_org uuid,p_offset bigint DEFAULT 0)
RETURNS void LANGUAGE plpgsql AS $meter$
DECLARE tbl text; charge bigint; total bigint:=0; q tw_identity.organization_database_quota_v1%rowtype;
BEGIN
 FOREACH tbl IN ARRAY ARRAY['organizations','memberships','invitations','audit','groups','group_grants','group_intake_settings','group_applicants','intake_rule_versions','data_submissions','data_case_events','data_case_workflow'] LOOP
  EXECUTE format('SELECT coalesce(sum(octet_length(convert_to(to_jsonb(t)::text,''UTF8''))),0)::bigint FROM tw_identity.%I t WHERE tw_identity.database_quota_scope_v1(%L,to_jsonb(t))=$1',tbl,tbl) INTO charge USING p_org;
  total:=total+charge;
 END LOOP;
 SELECT * INTO STRICT q FROM tw_identity.organization_database_quota_v1 WHERE org_id=p_org;
 IF q.used_bytes IS DISTINCT FROM total+p_offset THEN RAISE EXCEPTION 'Usage mismatch: actual %, expected %',q.used_bytes,total+p_offset; END IF;
 IF q.reserved_bytes IS DISTINCT FROM (SELECT coalesce(sum(remaining_bytes),0)::bigint FROM tw_identity.database_case_completion_v1 WHERE org_id=p_org) THEN RAISE EXCEPTION 'Case reserve accounting mismatch'; END IF;
END $meter$;
INSERT INTO auth.users(id,email,email_confirmed_at)
SELECT ('49800000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'quota'||i||'@example.invalid',now() FROM generate_series(1,3) i;
INSERT INTO auth.sessions(id,user_id)
SELECT ('49900000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('49800000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid FROM generate_series(1,3) i;
UPDATE tw_identity.data_intake_gate SET enabled=true,processing_enabled=true WHERE singleton;
DO $quota$
DECLARE
 owner_id uuid:='49800000-0000-4000-8000-000000000001';
 applicant uuid:='49800000-0000-4000-8000-000000000002';
 third uuid:='49800000-0000-4000-8000-000000000003';
 owner_claim text:=jsonb_build_object('sub',owner_id,'session_id','49900000-0000-4000-8000-000000000001')::text;
 applicant_claim text:=jsonb_build_object('sub',applicant,'session_id','49900000-0000-4000-8000-000000000002')::text;
 third_claim text:=jsonb_build_object('sub',third,'session_id','49900000-0000-4000-8000-000000000003')::text;
 field_id uuid:='49a00000-0000-4000-8000-000000000001';
 inv uuid:='49b00000-0000-4000-8000-000000000001';
 draft_key uuid:='49c00000-0000-4000-8000-000000000001';
 blocked_key uuid:='49c00000-0000-4000-8000-000000000002';
 org uuid; other_org uuid; grp uuid; invitation uuid; draft uuid;
 r jsonb; rev int; grp_rev int; receipt text; old_used bigint; old_reserved bigint; offset_bytes bigint; foreign_before bigint;
BEGIN
 EXECUTE 'SET LOCAL ROLE authenticated';
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 org:=(public.tw_c2_create_org('Quota organization')->>'organizationId')::uuid;
 invitation:=(public.tw_c2_invite(org,'quota2@example.invalid',false)->>'invitationId')::uuid;
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 PERFORM public.tw_c2_accept_invite(invitation);
 PERFORM set_config('request.jwt.claims',third_claim,true);
 other_org:=(public.tw_c2_create_org('Independent organization')->>'organizationId')::uuid;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 r:=public.tw_c3_group_directory_create(org,'Metered group',gen_random_uuid());
 grp:=(r->>'groupId')::uuid; grp_rev:=(r->>'revision')::int;
 r:=public.tw_c3_group_intake_command(org,grp,grp_rev,'update_intake',jsonb_build_object('instructions','Quota fixture','metadataFields',jsonb_build_array(jsonb_build_object('id',field_id,'label','Reference','type','short_text','required',true))));
 r:=public.tw_c3_group_intake_command(org,grp,(r->>'revision')::int,'update_eligibility',jsonb_build_object('mode','allowlist','applicantPrincipalIds',jsonb_build_array(applicant,third),'confirmScopeChange',true));
 r:=public.tw_d1_publish_rules(org,grp,(r->>'revision')::int,'concurrent');
 r:=public.tw_d1_set_intake(org,grp,(r->>'revision')::int,'open',true); grp_rev:=(r->>'revision')::int;
 EXECUTE 'RESET ROLE';
 PERFORM pg_temp.assert_pilot_meter(org);
 PERFORM pg_temp.assert_pilot_meter(other_org);
 SELECT used_bytes INTO STRICT foreign_before FROM tw_identity.organization_database_quota_v1 WHERE org_id=other_org;
 IF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND (enforcement_enabled OR limit_bytes IS NOT NULL OR reserved_bytes<>0)) THEN RAISE EXCEPTION 'new organization received unconfirmed allowance'; END IF;
 INSERT INTO tw_billing_private.organization_invoices VALUES(inv,org,0,0,now()-interval '1 hour',now()+interval '1 hour','USD',2900,'quota-fixture-ref');
 INSERT INTO tw_billing_private.organization_entitlement VALUES(org,inv);
 INSERT INTO tw_billing_private.organization_payment_receipts VALUES(inv,'quota-fixture-checkout','quota-fixture-ref','USD',2900);
 INSERT INTO tw_billing_private.organization_checkout_binding VALUES(inv,'quota-fixture-checkout','quota-fixture-ref');
 -- Test-only administrative setup; real enrollment guard is not installed.
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=0,enforcement_enabled=true WHERE org_id=org;
 EXECUTE 'SET LOCAL ROLE authenticated';
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 r:=public.tw_d1_create_draft(org,grp,1,draft_key); draft:=(r->>'submissionId')::uuid;
 IF public.tw_d1_create_draft(org,grp,1,draft_key)->>'submissionId' IS DISTINCT FROM draft::text THEN RAISE EXCEPTION 'draft replay failed'; END IF;
 r:=public.tw_d1_draft_command(draft,1,'save',jsonb_build_object(field_id::text,'Reference'));
 rev:=(r->>'revision')::int;
 EXECUTE 'RESET ROLE';
 PERFORM pg_temp.assert_pilot_meter(org);
 IF (SELECT remaining_bytes FROM tw_identity.database_case_completion_v1 WHERE submission_id=draft) IS DISTINCT FROM 32768::bigint THEN RAISE EXCEPTION 'draft reserve missing or consumed by ordinary edit'; END IF;
 -- Simulate an exactly full 1 GB allowance without allocating a gigabyte.
 SELECT limit_bytes-used_bytes-reserved_bytes INTO STRICT offset_bytes FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 UPDATE tw_identity.organization_database_quota_v1 SET used_bytes=used_bytes+offset_bytes WHERE org_id=org RETURNING used_bytes,reserved_bytes INTO old_used,old_reserved;
 EXECUTE 'SET LOCAL ROLE authenticated';
 PERFORM set_config('request.jwt.claims',third_claim,true);
 BEGIN
  PERFORM public.tw_d1_create_draft(org,grp,1,blocked_key);
  RAISE EXCEPTION 'capacity overflow draft accepted';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'Organization database capacity unavailable' THEN RAISE; END IF;
 END;
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 BEGIN
  PERFORM public.tw_d1_draft_command(draft,rev,'save',jsonb_build_object(field_id::text,repeat('x',120)));
  RAISE EXCEPTION 'capacity overflow save accepted';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'Organization database capacity unavailable' THEN RAISE; END IF;
 END;
 EXECUTE 'RESET ROLE';
 IF EXISTS(SELECT 1 FROM tw_identity.data_submissions WHERE creation_key=blocked_key) OR (SELECT count(*) FROM tw_identity.database_case_completion_v1 WHERE org_id=org)<>1 THEN RAISE EXCEPTION 'failed draft left a row or hold'; END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=old_used AND reserved_bytes=old_reserved) THEN RAISE EXCEPTION 'failed operation changed counters'; END IF;
 PERFORM pg_temp.assert_pilot_meter(org,offset_bytes);
 RAISE NOTICE 'PASS full-capacity draft and edit denial with atomic counter and reserve rollback';
 -- Remove synthetic offset before expiry; paid term still independently denies growth.
 UPDATE tw_identity.organization_database_quota_v1 SET used_bytes=used_bytes-offset_bytes WHERE org_id=org;
 UPDATE tw_billing_private.organization_invoices SET period_end=now()-interval '1 minute' WHERE invoice_id=inv;
 EXECUTE 'SET LOCAL ROLE authenticated';
 PERFORM set_config('request.jwt.claims',third_claim,true);
 BEGIN
  PERFORM public.tw_d1_create_draft(org,grp,1,blocked_key);
  RAISE EXCEPTION 'expired term draft accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Current organization subscription required' THEN RAISE; END IF;
 END;
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 r:=public.tw_d1_draft_command(draft,rev,'submit',NULL); receipt:=r->>'receiptId'; rev:=(r->>'revision')::int;
 IF receipt IS NULL THEN RAISE EXCEPTION 'existing case cannot submit after expiry'; END IF;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 r:=public.tw_d1_staff_command(org,grp,draft,rev,'start_review','');
 r:=public.tw_d1_staff_command(org,grp,draft,(r->'submission'->>'revision')::int,'approve','Fixture approved');
 r:=public.tw_d1_staff_command(org,grp,draft,(r->'submission'->>'revision')::int,'close','Fixture closed');
 IF r->'workflow'->>'state' IS DISTINCT FROM 'closed' OR r->'submission'->>'receiptId' IS DISTINCT FROM receipt THEN RAISE EXCEPTION 'closure lost receipt'; END IF;
 PERFORM public.tw_d1_set_intake(org,grp,grp_rev,'pause',true);
 PERFORM public.tw_c2_revoke_member(org,applicant);
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 IF public.tw_d1_my_submission(draft)->>'receiptId' IS DISTINCT FROM receipt THEN RAISE EXCEPTION 'revoked membership lost receipt'; END IF;
 EXECUTE 'RESET ROLE';
 PERFORM pg_temp.assert_pilot_meter(org);
 PERFORM pg_temp.assert_pilot_meter(other_org);
 IF (SELECT remaining_bytes FROM tw_identity.database_case_completion_v1 WHERE submission_id=draft) IS DISTINCT FROM 0::bigint OR (SELECT reserved_bytes FROM tw_identity.organization_database_quota_v1 WHERE org_id=org) IS DISTINCT FROM 0::bigint THEN RAISE EXCEPTION 'closed case did not release unused reserve'; END IF;
 IF (SELECT used_bytes FROM tw_identity.organization_database_quota_v1 WHERE org_id=other_org) IS DISTINCT FROM foreign_before THEN RAISE EXCEPTION 'quota charged another organization'; END IF;
 RAISE NOTICE 'PASS actual quota trigger: exact row accounting, independent tenants, draft hold, expired-term completion, closure release, pause and revocation';
END $quota$;
