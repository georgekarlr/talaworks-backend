-- Disposable, bounded terminal successor closure. No third cycle, payment or serving.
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
 OR to_regclass('tw_billing_journal_fixture.closed_cycles') IS NULL
 OR to_regclass('tw_billing_journal_fixture.successor_cycles') IS NULL
 OR to_regclass('tw_billing_journal_fixture.successor_invoice_reservations') IS NULL
 OR to_regclass('tw_billing_journal_fixture.successor_closed_cycles') IS NOT NULL
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.successor_invoice_reservations)
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.successor_cycles)
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.closed_cycles)
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.invoice_reservations)
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.reservations)
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable successor closure required'; END IF;
END $guard$;

SET LOCAL ROLE postgres;
CREATE TABLE tw_billing_journal_fixture.successor_closed_cycles(
 org_id uuid NOT NULL,account_id uuid NOT NULL,cycle_id uuid NOT NULL,
 principal_id uuid NOT NULL,session_id uuid NOT NULL,
 quote_id uuid NOT NULL,invoice_id uuid NOT NULL,
 PRIMARY KEY(org_id,account_id),
 FOREIGN KEY(org_id,account_id) REFERENCES tw_billing_journal_fixture.successor_invoice_reservations(org_id,account_id),
 FOREIGN KEY(cycle_id) REFERENCES tw_billing_journal_fixture.successor_cycles(cycle_id),
 FOREIGN KEY(org_id,account_id,quote_id) REFERENCES tw_billing_private.quote_drafts(org_id,account_id,id),
 FOREIGN KEY(invoice_id) REFERENCES tw_billing_private.invoice_drafts(id),
 FOREIGN KEY(principal_id) REFERENCES tw_identity.principals(id)
);
ALTER TABLE tw_billing_journal_fixture.successor_closed_cycles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_journal_fixture.successor_closed_cycles FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE TRIGGER immutable_row BEFORE UPDATE OR DELETE ON tw_billing_journal_fixture.successor_closed_cycles FOR EACH ROW EXECUTE FUNCTION tw_billing_private.reject_revision();
CREATE TRIGGER immutable_truncate BEFORE TRUNCATE ON tw_billing_journal_fixture.successor_closed_cycles FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.reject_revision();
CREATE FUNCTION tw_billing_journal_fixture.require_open_successor(p_org uuid,p_account uuid) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $body$
BEGIN
 PERFORM 1 FROM tw_billing_staff_fixture.revision WHERE org_id=p_org FOR SHARE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.successor_closed_cycles WHERE (org_id,account_id)=(p_org,p_account))
 THEN RAISE EXCEPTION 'Successor cycle closed or unavailable' USING ERRCODE='42501'; END IF;
END $body$;
REVOKE ALL ON FUNCTION tw_billing_journal_fixture.require_open_successor(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;

CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.successor_reserve(p_org uuid,p_account uuid,p_cycle uuid,p_prior_quote uuid,p_prior_invoice uuid,p_contract uuid,p_request uuid,p_db integer,p_tb integer,p_interval text,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; previous jsonb; cmd jsonb; r tw_billing_journal_fixture.successor_cycles%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_confirm IS DISTINCT FROM true OR p_cycle IS NULL OR p_request IS NULL OR p_contract IS NULL OR s IS NULL
 OR p_db IS NULL OR p_db NOT BETWEEN 0 AND 100000 OR p_tb IS NULL OR p_tb NOT BETWEEN 0 AND 100000 OR p_interval IS NULL OR p_interval NOT IN ('monthly','annual')
 THEN RAISE EXCEPTION 'Invalid successor reservation' USING ERRCODE='22023'; END IF;
 previous:=tw_billing_review_fixture_api.cycle_load(p_org,p_account);
 IF previous IS NULL OR previous->>'quoteId' IS DISTINCT FROM p_prior_quote::text OR previous->>'invoiceId' IS DISTINCT FROM p_prior_invoice::text
 THEN RETURN jsonb_build_object('status','blocked'); END IF;
 PERFORM 1 FROM tw_billing_staff_fixture.revision WHERE org_id=p_org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review revision unavailable' USING ERRCODE='42501'; END IF;
 PERFORM tw_billing_journal_fixture.require_open_successor(p_org,p_account);
 cmd:=jsonb_build_object('kind','quote','organizationId',p_org,'accountId',p_account,'requestId',p_request,'contractId',p_contract,'additionalDatabaseGb',p_db,'managedStorageTb',p_tb,'interval',p_interval);
 SELECT * INTO r FROM tw_billing_journal_fixture.successor_cycles WHERE (org_id,account_id)=(p_org,p_account);
 IF FOUND THEN
  IF (r.principal_id,r.session_id) IS DISTINCT FROM (a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  IF (r.cycle_id,r.prior_quote_id,r.prior_invoice_id,r.command) IS DISTINCT FROM (p_cycle,p_prior_quote,p_prior_invoice,cmd) THEN RETURN jsonb_build_object('status','blocked'); END IF;
  RETURN jsonb_build_object('status','existing-reservation');
 END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.contract_snapshots WHERE (org_id,account_id,id)=(p_org,p_account,p_contract))
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts WHERE (org_id,account_id,request_id)=(p_org,p_account,p_request))
 OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts WHERE (org_id,account_id,request_id)=(p_org,p_account,p_request))
 THEN RETURN jsonb_build_object('status','blocked'); END IF;
 INSERT INTO tw_billing_journal_fixture.successor_cycles(org_id,account_id,cycle_id,principal_id,session_id,prior_quote_id,prior_invoice_id,request_id,command)
 VALUES(p_org,p_account,p_cycle,a,s,p_prior_quote,p_prior_invoice,p_request,cmd);
 UPDATE tw_billing_staff_fixture.revision SET revision=revision+1 WHERE org_id=p_org;
 RETURN jsonb_build_object('status','reserved');
END $body$;
CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.successor_quote(p_org uuid,p_account uuid,p_cycle uuid,p_contract uuid,p_request uuid,p_db integer,p_tb integer,p_interval text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE r tw_billing_journal_fixture.successor_cycles%ROWTYPE; expected jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 r:=tw_billing_journal_fixture.require_successor(p_org,p_account,p_cycle);
 PERFORM tw_billing_journal_fixture.require_open_successor(p_org,p_account);
 expected:=jsonb_build_object('kind','quote','organizationId',p_org,'accountId',p_account,'requestId',p_request,'contractId',p_contract,'additionalDatabaseGb',p_db,'managedStorageTb',p_tb,'interval',p_interval);
 IF r.command IS DISTINCT FROM expected OR r.request_id IS DISTINCT FROM p_request THEN RAISE EXCEPTION 'Exact successor quotation required' USING ERRCODE='42501'; END IF;
 RETURN tw_billing_review_fixture_api.quote(p_org,p_account,p_contract,p_request,p_db,p_tb,p_interval);
END $body$;
CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.successor_invoice_reserve(p_org uuid,p_account uuid,p_cycle uuid,p_quote uuid,p_request uuid,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; c uuid; r tw_billing_journal_fixture.successor_invoice_reservations%ROWTYPE; scope_row record;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_confirm IS DISTINCT FROM true OR p_request IS NULL OR p_cycle IS NULL OR p_quote IS NULL OR s IS NULL THEN RAISE EXCEPTION 'Explicit successor invoice confirmation required' USING ERRCODE='22023'; END IF;
 -- Lock in the same order as successor reservation, before acquiring a shared parent lock.
 PERFORM 1 FROM tw_billing_staff_fixture.revision WHERE org_id=p_org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review revision unavailable' USING ERRCODE='42501'; END IF;
 PERFORM tw_billing_journal_fixture.require_open_successor(p_org,p_account);
 c:=tw_billing_journal_fixture.require_successor_invoice_parent(p_org,p_account,p_cycle,p_quote);
 SELECT * INTO r FROM tw_billing_journal_fixture.successor_invoice_reservations WHERE (org_id,account_id)=(p_org,p_account);
 IF FOUND THEN
  IF (r.principal_id,r.session_id) IS DISTINCT FROM (a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  IF (r.cycle_id,r.quote_id,r.contract_id,r.request_id) IS DISTINCT FROM (p_cycle,p_quote,c,p_request) THEN RETURN jsonb_build_object('status','blocked'); END IF;
  RETURN jsonb_build_object('status','existing-reservation');
 END IF;
 SELECT * INTO STRICT scope_row FROM tw_billing_private.current_billing_scope(p_org,p_account);
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts q JOIN tw_billing_private.quote_scope_evidence e ON e.quote_id=q.id
 WHERE (q.org_id,q.account_id,q.id)=(p_org,p_account,p_quote) AND q.expires_at>clock_timestamp()
 AND e.group_ids=scope_row.group_ids AND e.staff_ids=scope_row.staff_ids AND q.billable_members=cardinality(scope_row.staff_ids))
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts WHERE (org_id,account_id,request_id)=(p_org,p_account,p_request))
 OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts WHERE quote_id=p_quote OR (org_id,account_id,request_id)=(p_org,p_account,p_request))
 THEN RETURN jsonb_build_object('status','blocked'); END IF;
 INSERT INTO tw_billing_journal_fixture.successor_invoice_reservations(org_id,account_id,cycle_id,principal_id,session_id,request_id,quote_id,contract_id)
 VALUES(p_org,p_account,p_cycle,a,s,p_request,p_quote,c);
 UPDATE tw_billing_staff_fixture.revision SET revision=revision+1 WHERE org_id=p_org;
 RETURN jsonb_build_object('status','reserved');
END $body$;
CREATE OR REPLACE FUNCTION tw_billing_review_fixture_api.successor_invoice(p_org uuid,p_account uuid,p_cycle uuid,p_quote uuid,p_request uuid,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; c uuid; r tw_billing_journal_fixture.successor_invoice_reservations%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_confirm IS DISTINCT FROM true OR p_request IS NULL THEN RAISE EXCEPTION 'Explicit confirmation required' USING ERRCODE='22023'; END IF;
 c:=tw_billing_journal_fixture.require_successor_invoice_parent(p_org,p_account,p_cycle,p_quote);
 PERFORM tw_billing_journal_fixture.require_open_successor(p_org,p_account);
 SELECT * INTO r FROM tw_billing_journal_fixture.successor_invoice_reservations WHERE (org_id,account_id)=(p_org,p_account) FOR SHARE;
 IF NOT FOUND OR (r.cycle_id,r.principal_id,r.session_id,r.quote_id,r.contract_id,r.request_id) IS DISTINCT FROM (p_cycle,a,s,p_quote,c,p_request)
 THEN RAISE EXCEPTION 'Exact reserved successor invoice required' USING ERRCODE='42501'; END IF;
 RETURN tw_billing_review_fixture_api.invoice(p_org,p_account,p_quote,p_request,p_confirm);
END $body$;

CREATE FUNCTION tw_billing_review_fixture_api.successor_close(p_org uuid,p_account uuid,p_cycle uuid,p_quote uuid,p_invoice uuid,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid;s uuid;q jsonb;i jsonb;r tw_billing_journal_fixture.successor_closed_cycles%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_confirm IS DISTINCT FROM true OR p_cycle IS NULL OR p_quote IS NULL OR p_invoice IS NULL OR s IS NULL
 THEN RAISE EXCEPTION 'Explicit successor closure required' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM tw_billing_staff_fixture.revision WHERE org_id=p_org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review revision unavailable' USING ERRCODE='42501'; END IF;
 PERFORM tw_billing_journal_fixture.require_successor(p_org,p_account,p_cycle);
 SELECT * INTO r FROM tw_billing_journal_fixture.successor_closed_cycles WHERE (org_id,account_id)=(p_org,p_account);
 IF FOUND THEN
  IF (r.cycle_id,r.principal_id,r.session_id) IS DISTINCT FROM (p_cycle,a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object('status',CASE WHEN (r.quote_id,r.invoice_id)=(p_quote,p_invoice) THEN 'already-closed' ELSE 'blocked' END);
 END IF;
 q:=tw_billing_review_fixture_api.successor_load(p_org,p_account,p_cycle);
 IF q->'outcome'->>'status' IS DISTINCT FROM 'committed-review-draft' OR q->'outcome'->>'draftId' IS DISTINCT FROM p_quote::text
 THEN RETURN jsonb_build_object('status','blocked'); END IF;
 i:=tw_billing_review_fixture_api.successor_invoice_load(p_org,p_account,p_cycle);
 IF i->'outcome'->>'status' IS DISTINCT FROM 'committed-review-draft' OR i->'outcome'->>'draftId' IS DISTINCT FROM p_invoice::text
 OR i->'command'->>'quoteId' IS DISTINCT FROM p_quote::text
 OR i->>'contractId' IS DISTINCT FROM q->'command'->>'contractId'
 OR p_invoice::text IN (q->>'priorQuoteId',q->>'priorInvoiceId',p_quote::text)
 THEN RETURN jsonb_build_object('status','blocked'); END IF;
 INSERT INTO tw_billing_journal_fixture.successor_closed_cycles(org_id,account_id,cycle_id,principal_id,session_id,quote_id,invoice_id)
 VALUES(p_org,p_account,p_cycle,a,s,p_quote,p_invoice);
 UPDATE tw_billing_staff_fixture.revision SET revision=revision+1 WHERE org_id=p_org;
 RETURN jsonb_build_object('status','closed');
END $body$;
CREATE FUNCTION tw_billing_review_fixture_api.successor_closure_load(p_org uuid,p_account uuid,p_cycle uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid;s uuid;p tw_billing_journal_fixture.successor_cycles%ROWTYPE;r tw_billing_journal_fixture.successor_closed_cycles%ROWTYPE;q jsonb;i jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 p:=tw_billing_journal_fixture.require_successor(p_org,p_account,p_cycle);
 SELECT * INTO r FROM tw_billing_journal_fixture.successor_closed_cycles WHERE (org_id,account_id)=(p_org,p_account);
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF (r.cycle_id,r.principal_id,r.session_id) IS DISTINCT FROM (p_cycle,a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 q:=tw_billing_review_fixture_api.successor_load(p_org,p_account,p_cycle);
 i:=tw_billing_review_fixture_api.successor_invoice_load(p_org,p_account,p_cycle);
 IF q->'outcome'->>'status' IS DISTINCT FROM 'committed-review-draft' OR q->'outcome'->>'draftId' IS DISTINCT FROM r.quote_id::text
 OR i->'outcome'->>'status' IS DISTINCT FROM 'committed-review-draft' OR i->'outcome'->>'draftId' IS DISTINCT FROM r.invoice_id::text
 OR i->'command'->>'quoteId' IS DISTINCT FROM r.quote_id::text
 THEN RAISE EXCEPTION 'Closure evidence mismatch' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('status','closed','organizationId',p_org,'accountId',p_account,'cycleId',p_cycle,'priorQuoteId',p.prior_quote_id,'priorInvoiceId',p.prior_invoice_id,'quoteId',r.quote_id,'invoiceId',r.invoice_id,'payable',false);
END $body$;
REVOKE ALL ON FUNCTION tw_billing_review_fixture_api.successor_close(uuid,uuid,uuid,uuid,uuid,boolean),tw_billing_review_fixture_api.successor_closure_load(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT EXECUTE ON FUNCTION tw_billing_review_fixture_api.successor_close(uuid,uuid,uuid,uuid,uuid,boolean),tw_billing_review_fixture_api.successor_closure_load(uuid,uuid,uuid) TO tw_billing_review_fixture;
RESET ROLE;
DO $acl$
DECLARE t oid:='tw_billing_journal_fixture.successor_closed_cycles'::regclass;own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres');fixture oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_billing_review_fixture');f oid;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=t AND relowner=own AND relrowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=t)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','pg_read_all_data','pg_write_all_data') AND (has_table_privilege(r.oid,t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,t,'SELECT,INSERT,UPDATE,REFERENCES')))
 OR has_function_privilege(fixture,'tw_billing_journal_fixture.require_open_successor(uuid,uuid)','EXECUTE')
 OR has_function_privilege(fixture,'tw_billing_review_fixture_api.quote(uuid,uuid,uuid,uuid,integer,integer,text)','EXECUTE')
 OR has_function_privilege(fixture,'tw_billing_review_fixture_api.invoice(uuid,uuid,uuid,uuid,boolean)','EXECUTE')
 THEN RAISE EXCEPTION 'Synthetic successor closure boundary mismatch'; END IF;
 FOREACH f IN ARRAY ARRAY['tw_billing_review_fixture_api.successor_close(uuid,uuid,uuid,uuid,uuid,boolean)'::regprocedure::oid,'tw_billing_review_fixture_api.successor_closure_load(uuid,uuid,uuid)'::regprocedure::oid] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
  OR NOT has_function_privilege(fixture,f,'EXECUTE')
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee NOT IN (own,fixture) OR a.grantor<>own OR (a.grantee=fixture AND (a.privilege_type<>'EXECUTE' OR a.is_grantable))))
  OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','tw_billing_review_fixture') AND has_function_privilege(r.oid,f,'EXECUTE'))
  THEN RAISE EXCEPTION 'Synthetic successor closure wrapper boundary mismatch'; END IF;
 END LOOP;
END $acl$;
COMMIT;
