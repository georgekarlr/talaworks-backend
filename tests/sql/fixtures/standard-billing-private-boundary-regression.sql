-- Disposable-only boundary experiment; all added role/schema/commands roll back.
-- Run after the fixed 81-source scratch setup, before any concurrency races.
BEGIN ISOLATION LEVEL SERIALIZABLE;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin'
 OR current_database()<>'postgres' OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR current_setting('listen_addresses')<>'' OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolsuper)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='tw_billing_review_fixture')
 OR to_regnamespace('tw_billing_review_fixture_api') IS NOT NULL
 OR (SELECT count(*) FROM tw_billing_private.billing_accounts)<>1
 OR (SELECT count(*) FROM auth.users)<>3 OR (SELECT count(*) FROM auth.sessions)<>1
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable billing boundary fixture required'; END IF;
END $guard$;
CREATE ROLE tw_billing_review_fixture NOLOGIN NOINHERIT NOSUPERUSER NOCREATEROLE NOCREATEDB NOREPLICATION NOBYPASSRLS;
SET LOCAL ROLE postgres;
CREATE SCHEMA tw_billing_review_fixture_api AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA tw_billing_review_fixture_api FROM PUBLIC;

-- Deliberately usable only by a synthetic bootstrap session which has
-- explicitly SET ROLE to the NOLOGIN fixture. No real credential transport.
CREATE FUNCTION tw_billing_review_fixture_api.guard() RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $body$
BEGIN
 IF session_user<>'supabase_admin' OR current_setting('role',true) IS DISTINCT FROM 'tw_billing_review_fixture'
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR current_setting('transaction_isolation')<>'serializable'
 THEN RAISE EXCEPTION 'Synthetic billing boundary only' USING ERRCODE='42501'; END IF;
END $body$;
CREATE FUNCTION tw_billing_review_fixture_api.accounts(p_org uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; result jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_identity.actor();
 IF NOT EXISTS(SELECT 1 FROM tw_identity.memberships m JOIN tw_identity.organizations o ON o.id=m.org_id JOIN tw_identity.principals p ON p.id=m.principal_id WHERE m.org_id=p_org AND m.principal_id=a AND m.status='active' AND o.status='active' AND p.state='active')
 THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('accountId',q.account_id,'contractId',q.contract_id,'pricingVersion',q.pricing_version) ORDER BY q.account_id,q.contract_id),'[]'::jsonb)
 INTO result FROM (
 SELECT x.id AS account_id,c.id AS contract_id,c.pricing_version
 FROM tw_billing_private.billing_accounts x JOIN tw_billing_private.contract_snapshots c ON (c.org_id,c.account_id)=(x.org_id,x.id)
 WHERE x.org_id=p_org AND x.payer_principal_id=a ORDER BY x.id,c.id LIMIT 101
 ) q;
 IF jsonb_array_length(result)>100 THEN RAISE EXCEPTION 'Account discovery review limit' USING ERRCODE='23514'; END IF;
 RETURN result;
END $body$;
CREATE FUNCTION tw_billing_review_fixture_api.quote(p_org uuid,p_account uuid,p_contract uuid,p_request uuid,p_db integer,p_tb integer,p_interval text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE qid uuid; result jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 qid:=tw_billing_private.create_review_quote(p_org,p_account,p_contract,p_request,p_db,p_tb,p_interval);
 SELECT jsonb_build_object('draftId',q.id,'pricingVersion',q.pricing_version,'currency',v.currency,
 'billableMembers',q.billable_members,'additionalDatabaseGb',q.additional_database_gb,'managedStorageTb',q.managed_storage_tb,'interval',q.billing_interval,
 'baseMonthlyCents',q.base_cents,'additionalMembersMonthlyCents',q.additional_members_cents,'databaseMonthlyCents',q.database_cents,
 'managedStorageMonthlyCents',q.storage_cents,'monthlyTotalCents',q.monthly_total_cents,'intervalTotalCents',q.interval_total_cents,
 'includedDatabaseGb',q.included_database_gb,'totalDatabaseGb',q.included_database_gb+q.additional_database_gb,
 'expiresAt',to_char(q.expires_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))
 INTO STRICT result FROM tw_billing_private.quote_drafts q JOIN tw_billing_private.standard_price_versions v ON v.version=q.pricing_version
 WHERE (q.org_id,q.account_id,q.id,q.request_id)=(p_org,p_account,qid,p_request);
 RETURN result;
END $body$;
CREATE FUNCTION tw_billing_review_fixture_api.invoice(p_org uuid,p_account uuid,p_quote uuid,p_request uuid,p_confirm boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 RETURN jsonb_build_object('draftId',tw_billing_private.confirm_review_invoice(p_org,p_account,p_quote,p_request,p_confirm));
END $body$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_billing_review_fixture_api FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT USAGE ON SCHEMA tw_billing_review_fixture_api TO tw_billing_review_fixture;
GRANT EXECUTE ON FUNCTION tw_billing_review_fixture_api.accounts(uuid),tw_billing_review_fixture_api.quote(uuid,uuid,uuid,uuid,integer,integer,text),tw_billing_review_fixture_api.invoice(uuid,uuid,uuid,uuid,boolean) TO tw_billing_review_fixture;
RESET ROLE;
DO $acl$
BEGIN
 IF EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid OR r.oid=m.member WHERE r.rolname='tw_billing_review_fixture')
 OR has_schema_privilege('tw_billing_review_fixture','tw_billing_private','USAGE,CREATE')
 OR has_schema_privilege('tw_billing_review_fixture','tw_identity','USAGE,CREATE')
 OR has_schema_privilege('tw_billing_review_fixture','auth','USAGE,CREATE')
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('tw_billing_private','tw_identity','auth') AND c.relkind='r' AND (has_table_privilege('tw_billing_review_fixture',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege('tw_billing_review_fixture',c.oid,'SELECT,INSERT,UPDATE,REFERENCES')))
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','tw_billing_review_fixture','pg_read_all_data','pg_write_all_data') AND (has_schema_privilege(r.oid,'tw_billing_review_fixture_api','USAGE,CREATE') OR EXISTS(SELECT 1 FROM pg_proc p WHERE p.pronamespace='tw_billing_review_fixture_api'::regnamespace AND has_function_privilege(r.oid,p.oid,'EXECUTE'))))
 THEN RAISE EXCEPTION 'Synthetic boundary exposed unexpected privileges'; END IF;
END $acl$;
SET LOCAL ROLE tw_billing_review_fixture;
DO $review$
DECLARE o uuid:='00000000-0000-4000-8000-000000000011'; acct uuid:='00000000-0000-4000-8000-000000000031'; c uuid:='00000000-0000-4000-8000-000000000041';
 req uuid:='00000000-0000-4000-8000-000000000061'; invoice_req uuid:='00000000-0000-4000-8000-000000000062'; a jsonb; q jsonb; i jsonb;
 claims text:='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"00000000-0000-4000-8000-000000000101","role":"authenticated","is_anonymous":false}';
BEGIN
 PERFORM set_config('request.jwt.claims',claims,true); PERFORM set_config('request.jwt.claim',claims,true);
 a:=tw_billing_review_fixture_api.accounts(o);
 IF a IS DISTINCT FROM jsonb_build_array(jsonb_build_object('accountId',acct,'contractId',c,'pricingVersion','2026.12-standard-v1')) THEN RAISE EXCEPTION 'Account discovery mismatch'; END IF;
 q:=tw_billing_review_fixture_api.quote(o,acct,c,req,5,1,'annual');
 IF (q->>'billableMembers')::integer<>2 OR (q->>'monthlyTotalCents')::bigint<>4500 OR (q->>'intervalTotalCents')::bigint<>54000
 OR (SELECT count(*) FROM jsonb_object_keys(q))<>16 OR q ? 'staffIds' OR q ? 'payerPrincipalId' OR NOT (q ? 'expiresAt')
 THEN RAISE EXCEPTION 'Scoped quote projection mismatch'; END IF;
 IF tw_billing_review_fixture_api.quote(o,acct,c,req,5,1,'annual') IS DISTINCT FROM q THEN RAISE EXCEPTION 'Exact quote replay mismatch'; END IF;
 i:=tw_billing_review_fixture_api.invoice(o,acct,(q->>'draftId')::uuid,invoice_req,true);
 IF (SELECT count(*) FROM jsonb_object_keys(i))<>1 OR NOT (i ? 'draftId') THEN RAISE EXCEPTION 'Invoice projection mismatch'; END IF;
 BEGIN
  PERFORM 1 FROM tw_billing_private.quote_drafts;
  RAISE EXCEPTION 'Restricted fixture read private table';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM tw_billing_private.current_billing_scope(o,acct);
  RAISE EXCEPTION 'Restricted fixture bypassed wrapper';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM tw_billing_review_fixture_api.accounts('00000000-0000-4000-8000-000000000099');
  RAISE EXCEPTION 'Unrelated organization discovered';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"00000000-0000-4000-8000-000000000101","role":"authenticated","is_anonymous":false}',true);
 PERFORM set_config('request.jwt.claim',current_setting('request.jwt.claims'),true);
 BEGIN
  PERFORM tw_billing_review_fixture_api.quote(o,acct,c,gen_random_uuid(),0,0,'monthly');
  RAISE EXCEPTION 'Mismatched synthetic session accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $review$;
RESET ROLE;
DO $persist$
BEGIN
 IF (SELECT count(*) FROM tw_billing_private.quote_drafts)<>1 OR (SELECT count(*) FROM tw_billing_private.invoice_drafts WHERE state='review-draft')<>1
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Unexpected synthetic review outcome'; END IF;
END $persist$;
ROLLBACK;
DO $after$
BEGIN
 IF to_regnamespace('tw_billing_review_fixture_api') IS NOT NULL OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='tw_billing_review_fixture')
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.quote_scope_evidence) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 THEN RAISE EXCEPTION 'Restricted billing fixture rollback incomplete'; END IF;
END $after$;
