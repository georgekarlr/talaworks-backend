\set ON_ERROR_STOP on
-- Subset of later hosted function definitions on minimal dependencies.
-- No full migration, provider, signed token or actual entitlement is installed.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'fixture'
 OR current_setting('listen_addresses')<>'' OR EXISTS(SELECT 1 FROM auth.users)
 OR EXISTS(SELECT 1 FROM tw_identity.organizations)
 OR to_regnamespace('tw_attachment_http_private') IS NOT NULL
 OR to_regnamespace('tw_billing_private') IS NOT NULL
 THEN RAISE EXCEPTION 'Fresh socket-only pilot fixture required'; END IF;
END $guard$;
ALTER TABLE auth.users ADD COLUMN deleted_at timestamptz;
CREATE SCHEMA tw_attachment_http_private;
CREATE TABLE tw_attachment_http_private.registry(subject uuid PRIMARY KEY,purpose text NOT NULL,enabled boolean NOT NULL);
CREATE SCHEMA tw_billing_private;
-- Deliberately minimal column-compatible dependencies for the exact paid
-- predicate bodies; not the full invoice/settlement schema or its constraints.
CREATE TABLE tw_billing_private.organization_invoices(invoice_id uuid PRIMARY KEY,org_id uuid NOT NULL,additional_database_gb integer NOT NULL,managed_storage_tb integer NOT NULL,period_start timestamptz NOT NULL,period_end timestamptz NOT NULL,payable_currency text NOT NULL,payable_minor bigint NOT NULL,merchant_reference text NOT NULL);
CREATE TABLE tw_billing_private.organization_entitlement(org_id uuid PRIMARY KEY,invoice_id uuid NOT NULL);
CREATE TABLE tw_billing_private.organization_payment_receipts(invoice_id uuid PRIMARY KEY,provider_checkout_id text NOT NULL,merchant_reference text NOT NULL,currency text NOT NULL,paid_minor bigint NOT NULL);
CREATE TABLE tw_billing_private.organization_checkout_binding(invoice_id uuid PRIMARY KEY,checkout_id text NOT NULL,merchant_reference text NOT NULL);
\i :reviewed_functions
-- Original actor/bootstrap ACLs survive CREATE OR REPLACE. Match the private
-- helper denial in the fixture; complete hosted ACLs are reviewed separately.
REVOKE ALL ON FUNCTION tw_billing_private.paid_database_term_matches_v2(uuid,integer),tw_billing_private.paid_managed_bytes_v3(uuid,integer),tw_identity.data_only_quota_essential_v2(text,text,jsonb,jsonb,boolean,bigint) FROM PUBLIC,anon,authenticated;
INSERT INTO auth.users(id,email,email_confirmed_at)
SELECT ('49400000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'hosted-pilot'||i||'@example.invalid',now() FROM generate_series(1,5) i;
INSERT INTO auth.sessions(id,user_id)
SELECT ('49500000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,id FROM auth.users CROSS JOIN LATERAL (SELECT right(id::text,12)::integer AS i) q;
UPDATE auth.users SET deleted_at=now() WHERE id='49400000-0000-4000-8000-000000000002';
UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id='49400000-0000-4000-8000-000000000003';
UPDATE auth.sessions SET not_after=now()-interval '1 hour' WHERE user_id='49400000-0000-4000-8000-000000000004';
INSERT INTO tw_attachment_http_private.registry VALUES('49400000-0000-4000-8000-000000000005','transfer',false);
SET LOCAL ROLE authenticated;
DO $session$
DECLARE i int; claim jsonb; r jsonb;
BEGIN
 FOR i IN 1..5 LOOP
  claim:=jsonb_build_object('sub','49400000-0000-4000-8000-'||lpad(i::text,12,'0'),'session_id','49500000-0000-4000-8000-'||lpad(i::text,12,'0'));
  PERFORM set_config('request.jwt.claims',claim::text,true);
  IF i=1 THEN
   r:=public.tw_c2_session();
   IF r->'principal'->>'principalId' IS DISTINCT FROM claim->>'sub' THEN RAISE EXCEPTION 'valid hosted actor denied'; END IF;
  ELSE
   BEGIN PERFORM public.tw_c2_session(); RAISE EXCEPTION 'invalid actor accepted: %',i; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
   BEGIN PERFORM public.tw_c2_orgs(); RAISE EXCEPTION 'invalid actor listed organizations: %',i; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END IF;
 END LOOP;
 PERFORM set_config('request.jwt.claims','{"sub":"49400000-0000-4000-8000-000000000001","session_id":"49500000-0000-4000-8000-000000000001","is_anonymous":true}',true);
 BEGIN PERFORM public.tw_c2_session(); RAISE EXCEPTION 'anonymous claim accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims','{"sub":"49400000-0000-4000-8000-000000000001","session_id":"49500000-0000-4000-8000-000000000005"}',true);
 BEGIN PERFORM public.tw_c2_session(); RAISE EXCEPTION 'foreign session accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $session$;
RESET ROLE;
DO $verify$
BEGIN
 IF (SELECT count(*) FROM tw_identity.principals)<>1 OR (SELECT count(*) FROM tw_identity.identities)<>1 THEN RAISE EXCEPTION 'denied actor created identity'; END IF;
 RAISE NOTICE 'PASS selected exact hosted actor and bootstrap: deleted, banned, expired, machine, anonymous and foreign sessions denied';
END $verify$;
DO $paid$
DECLARE org uuid:='49600000-0000-4000-8000-000000000001'; other_org uuid:='49600000-0000-4000-8000-000000000002'; inv uuid:='49700000-0000-4000-8000-000000000001';
BEGIN
 IF tw_billing_private.paid_database_term_matches_v2(org,2) IS DISTINCT FROM false OR tw_billing_private.paid_managed_bytes_v3(org,2) IS NOT NULL THEN RAISE EXCEPTION 'unpaid allowance accepted'; END IF;
 INSERT INTO tw_billing_private.organization_invoices VALUES(inv,org,2,0,now()-interval '1 hour',now()+interval '1 hour','USD',2900,'fixture-ref');
 INSERT INTO tw_billing_private.organization_entitlement VALUES(org,inv);
 IF tw_billing_private.paid_database_term_matches_v2(org,2) IS DISTINCT FROM false THEN RAISE EXCEPTION 'invoice without receipt accepted'; END IF;
 INSERT INTO tw_billing_private.organization_payment_receipts VALUES(inv,'fixture-checkout','fixture-ref','USD',2900);
 IF tw_billing_private.paid_database_term_matches_v2(org,2) IS DISTINCT FROM false THEN RAISE EXCEPTION 'unbound receipt accepted'; END IF;
 INSERT INTO tw_billing_private.organization_checkout_binding VALUES(inv,'fixture-checkout','fixture-ref');
 IF tw_billing_private.paid_database_term_matches_v2(org,2) IS DISTINCT FROM true OR tw_billing_private.paid_managed_bytes_v3(org,2) IS DISTINCT FROM 0::bigint THEN RAISE EXCEPTION 'matching data-only term denied'; END IF;
 IF tw_billing_private.paid_database_term_matches_v2(other_org,2) IS DISTINCT FROM false OR tw_billing_private.paid_managed_bytes_v3(other_org,2) IS NOT NULL OR tw_billing_private.paid_database_term_matches_v2(org,3) IS DISTINCT FROM false OR tw_billing_private.paid_managed_bytes_v3(org,3) IS NOT NULL THEN RAISE EXCEPTION 'scope or allowance mismatch accepted'; END IF;
 UPDATE tw_billing_private.organization_payment_receipts SET paid_minor=2899 WHERE invoice_id=inv;
 IF tw_billing_private.paid_database_term_matches_v2(org,2) IS DISTINCT FROM false OR tw_billing_private.paid_managed_bytes_v3(org,2) IS NOT NULL THEN RAISE EXCEPTION 'payment amount mismatch accepted'; END IF;
 UPDATE tw_billing_private.organization_payment_receipts SET paid_minor=2900,currency='PHP' WHERE invoice_id=inv;
 IF tw_billing_private.paid_database_term_matches_v2(org,2) IS DISTINCT FROM false OR tw_billing_private.paid_managed_bytes_v3(org,2) IS NOT NULL THEN RAISE EXCEPTION 'currency mismatch accepted'; END IF;
 UPDATE tw_billing_private.organization_payment_receipts SET currency='USD' WHERE invoice_id=inv;
 UPDATE tw_billing_private.organization_invoices SET managed_storage_tb=2 WHERE invoice_id=inv;
 IF tw_billing_private.paid_database_term_matches_v2(org,2) IS DISTINCT FROM false OR tw_billing_private.paid_managed_bytes_v3(org,2) IS DISTINCT FROM 2000000000000::bigint THEN RAISE EXCEPTION 'managed allocation mismatch'; END IF;
 UPDATE tw_billing_private.organization_invoices SET period_end=now()-interval '1 minute' WHERE invoice_id=inv;
 IF tw_billing_private.paid_database_term_matches_v2(org,2) IS DISTINCT FROM false OR tw_billing_private.paid_managed_bytes_v3(org,2) IS NOT NULL THEN RAISE EXCEPTION 'expired term accepted'; END IF;
 RAISE NOTICE 'PASS exact paid-term predicates: scope, receipt, checkout, amount, currency, allowance and expiry';
END $paid$;
DO $essential$
DECLARE before_row jsonb:='{"id":"fixture","status":"active","can_create_groups":true}'; after_row jsonb:='{"id":"fixture","status":"revoked","can_create_groups":false}';
BEGIN
 IF tw_identity.data_only_quota_essential_v2('memberships','UPDATE',before_row,after_row,false,100) IS DISTINCT FROM true THEN RAISE EXCEPTION 'exact revocation blocked'; END IF;
 IF tw_identity.data_only_quota_essential_v2('memberships','UPDATE',before_row,after_row||'{"id":"other"}',false,100) IS DISTINCT FROM false THEN RAISE EXCEPTION 'unrelated membership growth exempted'; END IF;
 IF tw_identity.data_only_quota_essential_v2('data_case_events','INSERT',NULL,'{}',true,16384) IS DISTINCT FROM true OR tw_identity.data_only_quota_essential_v2('data_case_events','INSERT',NULL,'{}',true,16385) IS DISTINCT FROM false THEN RAISE EXCEPTION 'completion bound mismatch'; END IF;
 IF tw_identity.data_only_quota_essential_v2('groups','UPDATE','{"status":"paused","revision":1}','{"status":"active","revision":2}',false,0) IS DISTINCT FROM false OR tw_identity.data_only_quota_essential_v2('groups','UPDATE','{"status":"active","revision":2}','{"status":"paused","revision":3}',false,10) IS DISTINCT FROM true THEN RAISE EXCEPTION 'open/pause classification mismatch'; END IF;
 IF tw_identity.data_only_quota_essential_v2('audit','INSERT',NULL,'{"event":"group_created"}',false,100) IS DISTINCT FROM false THEN RAISE EXCEPTION 'unrelated audit exempted'; END IF;
 RAISE NOTICE 'PASS exact bounded completion and revocation classifier';
END $essential$;
\ir hosted-pilot-quota-regression.sql
\if :{?quota_race}
-- Only the private disposable runner supplies this variable. Normal tests
-- still roll back. Committed fixture rows are required by separate sessions.
\ir hosted-pilot-quota-race-setup.sql
COMMIT;
\else
\ir hosted-pilot-enrollment-regression.sql
\ir hosted-pilot-storage-accounting-regression.sql
\ir hosted-pilot-multipart-regression.sql
\ir hosted-pilot-publication-regression.sql
\ir hosted-pilot-removal-regression.sql
\ir hosted-pilot-recovery-regression.sql
\ir hosted-pilot-staff-output-regression.sql
\ir hosted-pilot-output-release-regression.sql
\i :migration_preflight_check
\i :removal_correction_check
\i :identifier_correction_check
ROLLBACK;
\endif
