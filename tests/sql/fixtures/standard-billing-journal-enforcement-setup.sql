-- Separate scratch-only experiment. Quote execution is bound to a committed
-- exact reservation. Invoice execution is deliberately closed in this mode.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin'
 OR current_database()<>'postgres' OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR current_setting('listen_addresses')<>'' OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolsuper)
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='supabase_auth_admin' AND NOT (rolcanlogin OR rolsuper OR rolbypassrls))
 OR to_regnamespace('tw_billing_review_fixture_api') IS NULL
 OR to_regnamespace('tw_billing_session_fixture') IS NULL
 OR to_regnamespace('tw_billing_staff_fixture') IS NULL
 OR (SELECT count(*) FROM auth.users)<>3 OR (SELECT count(*) FROM auth.sessions)<>1
 OR (SELECT count(*) FROM tw_billing_private.billing_accounts)<>1
 OR to_regnamespace('tw_billing_journal_fixture') IS NULL
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.reservations)
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable journal enforcement required'; END IF;
END $guard$;



SET LOCAL ROLE postgres;
CREATE FUNCTION tw_billing_review_fixture_api.journal_quote(p_org uuid,p_account uuid,p_contract uuid,p_request uuid,p_db integer,p_tb integer,p_interval text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; expected jsonb; r tw_billing_journal_fixture.reservations%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 expected:=jsonb_build_object('kind','quote','organizationId',p_org,'accountId',p_account,'requestId',p_request,'contractId',p_contract,'additionalDatabaseGb',p_db,'managedStorageTb',p_tb,'interval',p_interval);
 SELECT * INTO r FROM tw_billing_journal_fixture.reservations WHERE (org_id,account_id)=(p_org,p_account) FOR SHARE;
 IF NOT FOUND OR (r.principal_id,r.session_id,r.request_id) IS DISTINCT FROM (a,s,p_request)
 OR r.command IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Matching reserved review required' USING ERRCODE='42501'; END IF;
 RETURN tw_billing_review_fixture_api.quote(p_org,p_account,p_contract,p_request,p_db,p_tb,p_interval);
END $body$;
REVOKE ALL ON FUNCTION tw_billing_review_fixture_api.journal_quote(uuid,uuid,uuid,uuid,integer,integer,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT EXECUTE ON FUNCTION tw_billing_review_fixture_api.journal_quote(uuid,uuid,uuid,uuid,integer,integer,text) TO tw_billing_review_fixture;
-- No alternative unbound write route for the restricted role in this mode.
REVOKE EXECUTE ON FUNCTION tw_billing_review_fixture_api.quote(uuid,uuid,uuid,uuid,integer,integer,text),tw_billing_review_fixture_api.invoice(uuid,uuid,uuid,uuid,boolean) FROM tw_billing_review_fixture;
RESET ROLE;
DO $acl$
DECLARE f oid:='tw_billing_review_fixture_api.journal_quote(uuid,uuid,uuid,uuid,integer,integer,text)'::regprocedure; own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres'); fixture oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_billing_review_fixture');
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
 OR NOT has_function_privilege(fixture,f,'EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee NOT IN (own,fixture) OR a.grantor<>own OR (a.grantee=fixture AND (a.privilege_type<>'EXECUTE' OR a.is_grantable))))
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','tw_billing_review_fixture') AND has_function_privilege(r.oid,f,'EXECUTE'))
 OR has_function_privilege(fixture,'tw_billing_review_fixture_api.quote(uuid,uuid,uuid,uuid,integer,integer,text)','EXECUTE')
 OR has_function_privilege(fixture,'tw_billing_review_fixture_api.invoice(uuid,uuid,uuid,uuid,boolean)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_proc p WHERE p.pronamespace='tw_billing_private'::regnamespace AND has_function_privilege(fixture,p.oid,'EXECUTE'))
 OR has_table_privilege(fixture,'tw_billing_journal_fixture.reservations','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 THEN RAISE EXCEPTION 'Synthetic journal enforcement boundary mismatch'; END IF;
END $acl$;
COMMIT;
