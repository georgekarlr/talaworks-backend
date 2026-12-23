-- Disposable only, included after original quota checks in rollback branch.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='postgres')
 OR to_regclass('tw_identity.attachment_destinations') IS NOT NULL
 THEN RAISE EXCEPTION 'Expected isolated pilot enrollment checkpoint'; END IF;
END $guard$;
-- Exact D2 candidate destination and plan DDL. Other dependencies below
-- are explicitly minimal: not the hosted storage ledger or binding model.
create table tw_identity.attachment_destinations(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,group_id uuid not null,
 mode text not null check(mode in ('talaworks_managed','byos')),
 label text not null check(length(btrim(label)) between 1 and 80),
 quota_bytes bigint not null check(quota_bytes between 1 and 9007199254740991),
 enabled boolean not null default false,verified_at timestamptz,
 unique(org_id,group_id,id),foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create table tw_identity.group_attachment_plans(
 org_id uuid not null,group_id uuid primary key,
 mode text not null check(mode in ('none','talaworks_managed','byos')),
 destination_id uuid,slots jsonb not null default '[]'::jsonb check(jsonb_typeof(slots)='array' and jsonb_array_length(slots)<=5),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id),
 foreign key(org_id,group_id,destination_id) references tw_identity.attachment_destinations(org_id,group_id,id),
 check((mode='none' and destination_id is null and slots='[]'::jsonb) or (mode<>'none' and jsonb_array_length(slots)>0))
);
create index attachment_plans_destination on tw_identity.group_attachment_plans(destination_id);
alter table tw_identity.attachment_destinations enable row level security;
alter table tw_identity.group_attachment_plans enable row level security;
revoke all on tw_identity.attachment_destinations,tw_identity.group_attachment_plans from public,anon,authenticated;
CREATE TABLE tw_identity.attachment_rule_versions(org_id uuid NOT NULL);
CREATE TABLE tw_identity.approval_output_rule_versions(org_id uuid NOT NULL,policy text NOT NULL);
CREATE TABLE tw_identity.approval_output_drafts(submission_id uuid NOT NULL);
CREATE TABLE tw_identity.attachment_reservations(org_id uuid NOT NULL);
CREATE TABLE tw_identity.storage_attempts_v2(submission_id uuid NOT NULL);
CREATE TABLE tw_identity.storage_destination_budget_v2(destination_id uuid PRIMARY KEY);
CREATE TABLE tw_identity.managed_destination_bindings(destination_id uuid PRIMARY KEY);
CREATE TABLE tw_identity.byos_destination_bindings(destination_id uuid PRIMARY KEY);
\i :enrollment_functions
REVOKE ALL ON FUNCTION tw_identity.enable_paid_data_only_quota_v2(uuid),tw_identity.enable_paid_file_quota_v3(uuid),tw_identity.guard_data_only_quota_activation_v2() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER quota_data_only_activation_v2 BEFORE INSERT OR UPDATE OF enforcement_enabled,policy_mode ON tw_identity.organization_database_quota_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_data_only_quota_activation_v2();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.attachment_destinations FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
-- The installed functions require both session_user and current_user postgres.
-- Create that role only inside this fresh fixture transaction. No login,
-- password, persisted grant or production privilege is added.
CREATE ROLE postgres NOLOGIN SUPERUSER;
DO $wrong_installer$
BEGIN
 BEGIN
  PERFORM tw_identity.enable_paid_data_only_quota_v2(gen_random_uuid());
  RAISE EXCEPTION 'non-postgres installer accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Quota administrator required' THEN RAISE; END IF;
 END;
END $wrong_installer$;
SET LOCAL SESSION AUTHORIZATION postgres;
CREATE FUNCTION pg_temp.seed_enrollment_term(p_org uuid,p_invoice uuid,p_managed_tb int)
RETURNS void LANGUAGE plpgsql AS $seed$
BEGIN
 INSERT INTO tw_billing_private.organization_invoices VALUES(p_invoice,p_org,0,p_managed_tb,now()-interval '1 hour',now()+interval '1 hour','USD',2900,p_invoice::text);
 INSERT INTO tw_billing_private.organization_entitlement VALUES(p_org,p_invoice);
 INSERT INTO tw_billing_private.organization_payment_receipts VALUES(p_invoice,p_invoice::text,p_invoice::text,'USD',2900);
 INSERT INTO tw_billing_private.organization_checkout_binding VALUES(p_invoice,p_invoice::text,p_invoice::text);
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=0 WHERE org_id=p_org;
END $seed$;
DO $enrollment$
DECLARE
 owner_claim text:='{"sub":"49800000-0000-4000-8000-000000000001","session_id":"49900000-0000-4000-8000-000000000001"}';
 data_org uuid; file_org uuid; byos_org uuid; data_group uuid; fg1 uuid; fg2 uuid; bg uuid;
 data_invoice uuid:=gen_random_uuid(); file_invoice uuid:=gen_random_uuid(); byos_invoice uuid:=gen_random_uuid();
 d1 uuid:=gen_random_uuid(); d2 uuid:=gen_random_uuid(); b1 uuid:=gen_random_uuid();
 saved_used bigint; dest_charge bigint; q tw_identity.organization_database_quota_v1%rowtype;
BEGIN
 EXECUTE 'SET LOCAL ROLE authenticated';
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 data_org:=(public.tw_c2_create_org('Enrollment data only')->>'organizationId')::uuid;
 data_group:=(public.tw_c3_group_directory_create(data_org,'Data group',gen_random_uuid())->>'groupId')::uuid;
 file_org:=(public.tw_c2_create_org('Enrollment managed')->>'organizationId')::uuid;
 fg1:=(public.tw_c3_group_directory_create(file_org,'Managed first',gen_random_uuid())->>'groupId')::uuid;
 fg2:=(public.tw_c3_group_directory_create(file_org,'Managed second',gen_random_uuid())->>'groupId')::uuid;
 byos_org:=(public.tw_c2_create_org('Enrollment BYOS')->>'organizationId')::uuid;
 bg:=(public.tw_c3_group_directory_create(byos_org,'BYOS group',gen_random_uuid())->>'groupId')::uuid;
 BEGIN
  PERFORM tw_identity.enable_paid_data_only_quota_v2(data_org);
  RAISE EXCEPTION 'authenticated enrollment accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 EXECUTE 'RESET ROLE';
 BEGIN
  PERFORM tw_identity.enable_paid_data_only_quota_v2(data_org);
  RAISE EXCEPTION 'unpaid enrollment accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Paid quota enrollment unavailable' THEN RAISE; END IF;
 END;
 PERFORM pg_temp.seed_enrollment_term(data_org,data_invoice,0);
 IF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=data_org AND enforcement_enabled) THEN RAISE EXCEPTION 'paid record silently activated quota'; END IF;
 PERFORM tw_identity.enable_paid_data_only_quota_v2(data_org);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=data_org AND enforcement_enabled AND policy_mode='data_only' AND limit_bytes=1000000000) THEN RAISE EXCEPTION 'data-only enrollment mismatch'; END IF;
 BEGIN
  UPDATE tw_identity.organization_database_quota_v1 SET enforcement_enabled=false WHERE org_id=data_org;
  RAISE EXCEPTION 'deactivation accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Quota policy transition requires migration' THEN RAISE; END IF;
 END;
 BEGIN
  UPDATE tw_identity.organization_database_quota_v1 SET policy_mode='files' WHERE org_id=data_org;
  RAISE EXCEPTION 'mode conversion accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Quota policy transition requires migration' THEN RAISE; END IF;
 END;
 BEGIN
  INSERT INTO tw_identity.attachment_destinations(org_id,group_id,mode,label,quota_bytes) VALUES(data_org,data_group,'byos','Denied',100);
  RAISE EXCEPTION 'data-only destination admitted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'File lifecycle is unavailable for data-only quota enforcement' THEN RAISE; END IF;
 END;
 PERFORM pg_temp.assert_pilot_meter(data_org);
 PERFORM pg_temp.seed_enrollment_term(file_org,file_invoice,1);
 BEGIN
  PERFORM tw_identity.enable_paid_file_quota_v3(file_org);
  RAISE EXCEPTION 'file enrollment without destination accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Initial file quota enrollment unavailable' THEN RAISE; END IF;
 END;
 -- Two allocations, one deliberately disabled. Both count toward 1 TB.
 INSERT INTO tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes,enabled) VALUES
 (d1,file_org,fg1,'talaworks_managed','First managed',600000000000,true),
 (d2,file_org,fg2,'talaworks_managed','Second managed',400000000000,false);
 BEGIN
  PERFORM tw_identity.enable_paid_file_quota_v3(file_org);
  RAISE EXCEPTION 'file enrollment without bindings/budgets accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Initial file quota enrollment unavailable' THEN RAISE; END IF;
 END;
 INSERT INTO tw_identity.storage_destination_budget_v2 VALUES(d1),(d2);
 INSERT INTO tw_identity.managed_destination_bindings VALUES(d1),(d2);
 UPDATE tw_identity.attachment_destinations SET quota_bytes=400000000001 WHERE id=d2;
 BEGIN
  PERFORM tw_identity.enable_paid_file_quota_v3(file_org);
  RAISE EXCEPTION 'overallocated file enrollment accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Initial file quota enrollment unavailable' THEN RAISE; END IF;
 END;
 UPDATE tw_identity.attachment_destinations SET quota_bytes=400000000000 WHERE id=d2;
 PERFORM tw_identity.enable_paid_file_quota_v3(file_org);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=file_org AND enforcement_enabled AND policy_mode='files') THEN RAISE EXCEPTION 'managed enrollment failed'; END IF;
 SELECT used_bytes INTO STRICT saved_used FROM tw_identity.organization_database_quota_v1 WHERE org_id=file_org;
 BEGIN
  UPDATE tw_identity.attachment_destinations SET quota_bytes=600000000001 WHERE id=d1;
  RAISE EXCEPTION 'shared allocation overspent';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'Managed organization file allocation exceeds paid allowance' THEN RAISE; END IF;
 END;
 IF (SELECT quota_bytes FROM tw_identity.attachment_destinations WHERE id=d1) IS DISTINCT FROM 600000000000::bigint OR (SELECT used_bytes FROM tw_identity.organization_database_quota_v1 WHERE org_id=file_org) IS DISTINCT FROM saved_used THEN RAISE EXCEPTION 'failed allocation changed row or meter'; END IF;
 UPDATE tw_identity.attachment_destinations SET enabled=true WHERE id=d2;
 -- Independent BYOS allowance: no managed TB purchase.
 PERFORM pg_temp.seed_enrollment_term(byos_org,byos_invoice,0);
 INSERT INTO tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes,enabled) VALUES(b1,byos_org,bg,'byos','Independent BYOS',2000000000000,false);
 INSERT INTO tw_identity.storage_destination_budget_v2 VALUES(b1);
 INSERT INTO tw_identity.byos_destination_bindings VALUES(b1);
 PERFORM tw_identity.enable_paid_file_quota_v3(byos_org);
 UPDATE tw_identity.attachment_destinations SET enabled=true WHERE id=b1;
 IF tw_billing_private.paid_managed_bytes_v3(byos_org,0) IS DISTINCT FROM 0::bigint THEN RAISE EXCEPTION 'BYOS acquired managed entitlement'; END IF;
 BEGIN
  INSERT INTO tw_identity.attachment_destinations(org_id,group_id,mode,label,quota_bytes) VALUES(byos_org,bg,'talaworks_managed','Denied managed',1);
  RAISE EXCEPTION 'BYOS acquired unpaid managed allocation';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'Managed organization file allocation exceeds paid allowance' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.require_paid_file_allocation_v3(file_org,0,b1);
  RAISE EXCEPTION 'foreign destination admitted';
 EXCEPTION WHEN no_data_found THEN NULL;
 END;
 UPDATE tw_billing_private.organization_invoices SET period_end=now()-interval '1 minute' WHERE invoice_id=file_invoice;
 -- Disabling is a bounded essential transition; enablement or growth is
 -- new work and needs a current term. Existing allocated bytes stay counted.
 UPDATE tw_identity.attachment_destinations SET enabled=false WHERE id=d2;
 BEGIN
  UPDATE tw_identity.attachment_destinations SET enabled=true WHERE id=d2;
  RAISE EXCEPTION 'expired destination enabled';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Current organization subscription required' THEN RAISE; END IF;
 END;
 BEGIN
  UPDATE tw_identity.attachment_destinations SET quota_bytes=600000000001 WHERE id=d1;
  RAISE EXCEPTION 'expired allocation increased';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Current organization subscription required' THEN RAISE; END IF;
 END;
 IF (SELECT sum(quota_bytes) FROM tw_identity.attachment_destinations WHERE org_id=file_org) IS DISTINCT FROM 1000000000000::numeric OR (SELECT enabled FROM tw_identity.attachment_destinations WHERE id=d2) IS DISTINCT FROM false THEN RAISE EXCEPTION 'expiry changed allocation or prevented disablement'; END IF;
 -- The earlier meter helper covers core tables only; explicitly include
 -- destination JSONB bytes, not fixture-only unmetered dependency rows.
 SELECT sum(octet_length(convert_to(to_jsonb(t)::text,'UTF8'))) INTO dest_charge FROM tw_identity.attachment_destinations t WHERE org_id=file_org;
 PERFORM pg_temp.assert_pilot_meter(file_org,dest_charge);
 SELECT sum(octet_length(convert_to(to_jsonb(t)::text,'UTF8'))) INTO dest_charge FROM tw_identity.attachment_destinations t WHERE org_id=byos_org;
 PERFORM pg_temp.assert_pilot_meter(byos_org,dest_charge);
 RAISE NOTICE 'PASS actual paid enrollment guard and destination trigger: explicit activation, data-only denial, shared managed allocation, independent BYOS, expiry and rollback';
END $enrollment$;
RESET SESSION AUTHORIZATION;
