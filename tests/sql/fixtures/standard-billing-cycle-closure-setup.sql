-- Independent disposable completed-cycle closure; no reopening or rotation.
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
 OR to_regclass('tw_billing_journal_fixture.invoice_reservations') IS NULL
 OR to_regclass('tw_billing_journal_fixture.closed_cycles') IS NOT NULL
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.invoice_reservations)
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.reservations)
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable cycle closure required'; END IF;
END $guard$;





SET LOCAL ROLE postgres;
CREATE TABLE tw_billing_journal_fixture.closed_cycles(
 org_id uuid NOT NULL, account_id uuid NOT NULL, principal_id uuid NOT NULL, session_id uuid NOT NULL,
 quote_id uuid NOT NULL, invoice_id uuid NOT NULL,
 PRIMARY KEY(org_id,account_id),
 FOREIGN KEY(org_id,account_id) REFERENCES tw_billing_journal_fixture.invoice_reservations(org_id,account_id),
 FOREIGN KEY(org_id,account_id,quote_id) REFERENCES tw_billing_private.quote_drafts(org_id,account_id,id),
 FOREIGN KEY(principal_id) REFERENCES tw_identity.principals(id)
);
ALTER TABLE tw_billing_journal_fixture.closed_cycles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_journal_fixture.closed_cycles FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE TRIGGER immutable_row BEFORE UPDATE OR DELETE ON tw_billing_journal_fixture.closed_cycles FOR EACH ROW EXECUTE FUNCTION tw_billing_private.reject_revision();
CREATE TRIGGER immutable_truncate BEFORE TRUNCATE ON tw_billing_journal_fixture.closed_cycles FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.reject_revision();
CREATE FUNCTION tw_billing_journal_fixture.require_open_cycle(p_org uuid,p_account uuid) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $body$
BEGIN
 -- Acquire revision after the existing payer/org lock. Closing advances it,
 -- so a stale serializable snapshot cannot authorize a write after closure.
 PERFORM 1 FROM tw_billing_staff_fixture.revision WHERE org_id=p_org FOR SHARE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.closed_cycles WHERE (org_id,account_id)=(p_org,p_account)) THEN RAISE EXCEPTION 'Review cycle closed or unavailable' USING ERRCODE='42501'; END IF;
END $body$;
REVOKE ALL ON FUNCTION tw_billing_journal_fixture.require_open_cycle(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.journal_reserve(p_org uuid,p_account uuid,p_request uuid,p_kind text,p_contract uuid,p_db integer,p_tb integer,p_interval text,p_quote uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; cmd jsonb; prior tw_billing_journal_fixture.reservations%ROWTYPE; outcome jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 PERFORM tw_billing_journal_fixture.require_open_cycle(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_request IS NULL OR s IS NULL THEN RAISE EXCEPTION 'Invalid journal scope' USING ERRCODE='22023'; END IF;
 cmd:=jsonb_build_object('kind',p_kind,'organizationId',p_org,'accountId',p_account,'requestId',p_request);
 IF p_kind='quote' AND p_contract IS NOT NULL AND p_db BETWEEN 0 AND 100000 AND p_tb BETWEEN 0 AND 100000 AND p_interval IN ('monthly','annual') AND p_quote IS NULL THEN
  IF NOT EXISTS(SELECT 1 FROM tw_billing_private.contract_snapshots WHERE (org_id,account_id,id)=(p_org,p_account,p_contract)) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  cmd:=cmd||jsonb_build_object('contractId',p_contract,'additionalDatabaseGb',p_db,'managedStorageTb',p_tb,'interval',p_interval);
 ELSIF p_kind='confirm-invoice' AND p_quote IS NOT NULL AND p_contract IS NULL AND p_db IS NULL AND p_tb IS NULL AND p_interval IS NULL THEN
  IF NOT EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts WHERE (org_id,account_id,id)=(p_org,p_account,p_quote)) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  cmd:=cmd||jsonb_build_object('quoteId',p_quote,'confirm',true);
 ELSE RAISE EXCEPTION 'Invalid journal command' USING ERRCODE='22023';
 END IF;
 SELECT * INTO prior FROM tw_billing_journal_fixture.reservations WHERE (org_id,account_id)=(p_org,p_account);
 IF FOUND THEN
  IF (prior.principal_id,prior.session_id) IS DISTINCT FROM (a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  IF prior.command IS DISTINCT FROM cmd THEN RETURN jsonb_build_object('status','blocked'); END IF;
  RETURN jsonb_build_object('status','existing-reservation');
 END IF;
 outcome:=tw_billing_review_fixture_api.reconcile(p_org,p_account,p_request,p_kind,p_contract,p_db,p_tb,p_interval,p_quote);
 IF outcome->>'status' IS DISTINCT FROM 'not-observed' THEN RETURN jsonb_build_object('status','blocked'); END IF;
 INSERT INTO tw_billing_journal_fixture.reservations(org_id,account_id,principal_id,session_id,request_id,command) VALUES(p_org,p_account,a,s,p_request,cmd);
 RETURN jsonb_build_object('status','reserved');
END $body$;
CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.journal_quote(p_org uuid,p_account uuid,p_contract uuid,p_request uuid,p_db integer,p_tb integer,p_interval text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; expected jsonb; r tw_billing_journal_fixture.reservations%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 PERFORM tw_billing_journal_fixture.require_open_cycle(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 expected:=jsonb_build_object('kind','quote','organizationId',p_org,'accountId',p_account,'requestId',p_request,'contractId',p_contract,'additionalDatabaseGb',p_db,'managedStorageTb',p_tb,'interval',p_interval);
 SELECT * INTO r FROM tw_billing_journal_fixture.reservations WHERE (org_id,account_id)=(p_org,p_account) FOR SHARE;
 IF NOT FOUND OR (r.principal_id,r.session_id,r.request_id) IS DISTINCT FROM (a,s,p_request)
 OR r.command IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Matching reserved review required' USING ERRCODE='42501'; END IF;
 RETURN tw_billing_review_fixture_api.quote(p_org,p_account,p_contract,p_request,p_db,p_tb,p_interval);
END $body$;
CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.invoice_reserve(p_org uuid,p_account uuid,p_quote uuid,p_request uuid,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; c uuid; r tw_billing_journal_fixture.invoice_reservations%ROWTYPE; scope_row record;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 PERFORM tw_billing_journal_fixture.require_open_cycle(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_confirm IS DISTINCT FROM true OR p_request IS NULL OR s IS NULL THEN RAISE EXCEPTION 'Explicit confirmation required' USING ERRCODE='22023'; END IF;
 c:=tw_billing_journal_fixture.require_parent_quote(p_org,p_account,p_quote);
 SELECT * INTO r FROM tw_billing_journal_fixture.invoice_reservations WHERE (org_id,account_id)=(p_org,p_account);
 IF FOUND THEN
  IF (r.principal_id,r.session_id) IS DISTINCT FROM (a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  IF (r.quote_id,r.contract_id,r.request_id) IS DISTINCT FROM (p_quote,c,p_request) THEN RETURN jsonb_build_object('status','blocked'); END IF;
  RETURN jsonb_build_object('status','existing-reservation');
 END IF;
 SELECT * INTO STRICT scope_row FROM tw_billing_private.current_billing_scope(p_org,p_account);
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts q JOIN tw_billing_private.quote_scope_evidence e ON e.quote_id=q.id
 WHERE (q.org_id,q.account_id,q.id)=(p_org,p_account,p_quote) AND q.expires_at>clock_timestamp()
 AND e.group_ids=scope_row.group_ids AND e.staff_ids=scope_row.staff_ids AND q.billable_members=cardinality(scope_row.staff_ids))
 OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts WHERE quote_id=p_quote OR (org_id,account_id,request_id)=(p_org,p_account,p_request))
 THEN RETURN jsonb_build_object('status','blocked'); END IF;
 INSERT INTO tw_billing_journal_fixture.invoice_reservations(org_id,account_id,principal_id,session_id,request_id,quote_id,contract_id) VALUES(p_org,p_account,a,s,p_request,p_quote,c);
 RETURN jsonb_build_object('status','reserved');
END $body$;
CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.journal_invoice(p_org uuid,p_account uuid,p_quote uuid,p_request uuid,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; c uuid; r tw_billing_journal_fixture.invoice_reservations%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 PERFORM tw_billing_journal_fixture.require_open_cycle(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_confirm IS DISTINCT FROM true THEN RAISE EXCEPTION 'Explicit confirmation required' USING ERRCODE='22023'; END IF;
 c:=tw_billing_journal_fixture.require_parent_quote(p_org,p_account,p_quote);
 SELECT * INTO r FROM tw_billing_journal_fixture.invoice_reservations WHERE (org_id,account_id)=(p_org,p_account) FOR SHARE;
 IF NOT FOUND OR (r.principal_id,r.session_id,r.quote_id,r.contract_id,r.request_id) IS DISTINCT FROM (a,s,p_quote,c,p_request)
 THEN RAISE EXCEPTION 'Exact reserved invoice required' USING ERRCODE='42501'; END IF;
 RETURN tw_billing_review_fixture_api.invoice(p_org,p_account,p_quote,p_request,p_confirm);
END $body$;
CREATE FUNCTION tw_billing_review_fixture_api.close_cycle(p_org uuid,p_account uuid,p_quote uuid,p_invoice uuid,p_confirm boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; q jsonb; i jsonb; r tw_billing_journal_fixture.closed_cycles%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_confirm IS DISTINCT FROM true OR p_quote IS NULL OR p_invoice IS NULL OR s IS NULL THEN RAISE EXCEPTION 'Explicit review closure required' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM tw_billing_staff_fixture.revision WHERE org_id=p_org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review revision unavailable' USING ERRCODE='42501'; END IF;
 SELECT * INTO r FROM tw_billing_journal_fixture.closed_cycles WHERE (org_id,account_id)=(p_org,p_account);
 IF FOUND THEN
  IF (r.principal_id,r.session_id) IS DISTINCT FROM (a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object('status',CASE WHEN (r.quote_id,r.invoice_id)=(p_quote,p_invoice) THEN 'already-closed' ELSE 'blocked' END);
 END IF;
 q:=tw_billing_review_fixture_api.journal_load(p_org,p_account);
 i:=tw_billing_review_fixture_api.invoice_load(p_org,p_account);
 IF q->'outcome'->>'status' IS DISTINCT FROM 'committed-review-draft'
 OR i->'outcome'->>'status' IS DISTINCT FROM 'committed-review-draft'
 OR q->'outcome'->>'draftId' IS DISTINCT FROM p_quote::text
 OR i->'outcome'->>'draftId' IS DISTINCT FROM p_invoice::text
 OR i->'command'->>'quoteId' IS DISTINCT FROM p_quote::text
 THEN RETURN jsonb_build_object('status','blocked'); END IF;
 INSERT INTO tw_billing_journal_fixture.closed_cycles(org_id,account_id,principal_id,session_id,quote_id,invoice_id) VALUES(p_org,p_account,a,s,p_quote,p_invoice);
 UPDATE tw_billing_staff_fixture.revision SET revision=revision+1 WHERE org_id=p_org;
 RETURN jsonb_build_object('status','closed');
END $body$;
CREATE FUNCTION tw_billing_review_fixture_api.cycle_load(p_org uuid,p_account uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; r tw_billing_journal_fixture.closed_cycles%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 SELECT * INTO r FROM tw_billing_journal_fixture.closed_cycles WHERE (org_id,account_id)=(p_org,p_account);
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF (r.principal_id,r.session_id) IS DISTINCT FROM (a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('status','closed','organizationId',p_org,'accountId',p_account,'quoteId',r.quote_id,'invoiceId',r.invoice_id,'payable',false);
END $body$;
REVOKE ALL ON FUNCTION tw_billing_review_fixture_api.close_cycle(uuid,uuid,uuid,uuid,boolean),tw_billing_review_fixture_api.cycle_load(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT EXECUTE ON FUNCTION tw_billing_review_fixture_api.close_cycle(uuid,uuid,uuid,uuid,boolean),tw_billing_review_fixture_api.cycle_load(uuid,uuid) TO tw_billing_review_fixture;
RESET ROLE;
DO $acl$
DECLARE t oid:='tw_billing_journal_fixture.closed_cycles'::regclass; own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres'); fixture oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_billing_review_fixture'); f oid;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=t AND relowner=own AND relrowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=t)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','pg_read_all_data','pg_write_all_data') AND (has_table_privilege(r.oid,t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,t,'SELECT,INSERT,UPDATE,REFERENCES')))
 OR has_function_privilege(fixture,'tw_billing_journal_fixture.require_open_cycle(uuid,uuid)','EXECUTE')
 OR has_function_privilege(fixture,'tw_billing_review_fixture_api.quote(uuid,uuid,uuid,uuid,integer,integer,text)','EXECUTE')
 OR has_function_privilege(fixture,'tw_billing_review_fixture_api.invoice(uuid,uuid,uuid,uuid,boolean)','EXECUTE')
 THEN RAISE EXCEPTION 'Synthetic closure boundary mismatch'; END IF;
 FOREACH f IN ARRAY ARRAY['tw_billing_review_fixture_api.close_cycle(uuid,uuid,uuid,uuid,boolean)'::regprocedure::oid,'tw_billing_review_fixture_api.cycle_load(uuid,uuid)'::regprocedure::oid] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
  OR NOT has_function_privilege(fixture,f,'EXECUTE')
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee NOT IN (own,fixture) OR a.grantor<>own OR (a.grantee=fixture AND (a.privilege_type<>'EXECUTE' OR a.is_grantable))))
  OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','tw_billing_review_fixture') AND has_function_privilege(r.oid,f,'EXECUTE'))
  THEN RAISE EXCEPTION 'Synthetic closure wrapper boundary mismatch'; END IF;
 END LOOP;
END $acl$;
COMMIT;
