-- Independent disposable review: retain the original quotation reservation,
-- append one immutable invoice reservation tied to that committed quotation.
-- No serving route, reset, payment, or entitlement.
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
 OR to_regclass('tw_billing_journal_fixture.invoice_reservations') IS NOT NULL
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.reservations)
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable invoice reservation required'; END IF;
END $guard$;




SET LOCAL ROLE postgres;
CREATE TABLE tw_billing_journal_fixture.invoice_reservations(
 org_id uuid NOT NULL, account_id uuid NOT NULL, principal_id uuid NOT NULL, session_id uuid NOT NULL,
 request_id uuid NOT NULL, quote_id uuid NOT NULL, contract_id uuid NOT NULL,
 PRIMARY KEY(org_id,account_id),
 FOREIGN KEY(org_id,account_id) REFERENCES tw_billing_journal_fixture.reservations(org_id,account_id),
 FOREIGN KEY(org_id,account_id,quote_id) REFERENCES tw_billing_private.quote_drafts(org_id,account_id,id),
 FOREIGN KEY(principal_id) REFERENCES tw_identity.principals(id)
);
ALTER TABLE tw_billing_journal_fixture.invoice_reservations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_journal_fixture.invoice_reservations FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE TRIGGER immutable_row BEFORE UPDATE OR DELETE ON tw_billing_journal_fixture.invoice_reservations FOR EACH ROW EXECUTE FUNCTION tw_billing_private.reject_revision();
CREATE TRIGGER immutable_truncate BEFORE TRUNCATE ON tw_billing_journal_fixture.invoice_reservations FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.reject_revision();
-- Owner-internal helper independently binds the quote to the original journal
-- and derives the contract from the immutable quote row. Never takes an actor.
CREATE FUNCTION tw_billing_journal_fixture.require_parent_quote(p_org uuid,p_account uuid,p_quote uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $body$
DECLARE parent jsonb; contract_ref uuid;
BEGIN
 parent:=tw_billing_review_fixture_api.journal_load(p_org,p_account);
 IF parent IS NULL OR parent->'command'->>'kind' IS DISTINCT FROM 'quote'
 OR parent->'outcome'->>'status' IS DISTINCT FROM 'committed-review-draft'
 OR parent->'outcome'->>'draftId' IS DISTINCT FROM p_quote::text
 THEN RAISE EXCEPTION 'Original reserved quote required' USING ERRCODE='42501'; END IF;
 SELECT contract_id INTO contract_ref FROM tw_billing_private.quote_drafts WHERE (org_id,account_id,id)=(p_org,p_account,p_quote);
 IF NOT FOUND OR parent->'command'->>'contractId' IS DISTINCT FROM contract_ref::text THEN RAISE EXCEPTION 'Original reserved quote required' USING ERRCODE='42501'; END IF;
 RETURN contract_ref;
END $body$;
REVOKE ALL ON FUNCTION tw_billing_journal_fixture.require_parent_quote(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE FUNCTION tw_billing_review_fixture_api.invoice_reserve(p_org uuid,p_account uuid,p_quote uuid,p_request uuid,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; c uuid; r tw_billing_journal_fixture.invoice_reservations%ROWTYPE; scope_row record;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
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
CREATE FUNCTION tw_billing_review_fixture_api.invoice_load(p_org uuid,p_account uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; r tw_billing_journal_fixture.invoice_reservations%ROWTYPE; outcome jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 SELECT * INTO r FROM tw_billing_journal_fixture.invoice_reservations WHERE (org_id,account_id)=(p_org,p_account);
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF (r.principal_id,r.session_id) IS DISTINCT FROM (a,s) OR r.contract_id IS DISTINCT FROM tw_billing_journal_fixture.require_parent_quote(p_org,p_account,r.quote_id)
 THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 outcome:=tw_billing_review_fixture_api.reconcile(p_org,p_account,r.request_id,'confirm-invoice',NULL,NULL,NULL,NULL,r.quote_id);
 RETURN jsonb_build_object('contractId',r.contract_id,'command',jsonb_build_object('kind','confirm-invoice','organizationId',p_org,'accountId',p_account,'requestId',r.request_id,'quoteId',r.quote_id,'confirm',true),'outcome',outcome);
END $body$;
CREATE FUNCTION tw_billing_review_fixture_api.journal_invoice(p_org uuid,p_account uuid,p_quote uuid,p_request uuid,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; c uuid; r tw_billing_journal_fixture.invoice_reservations%ROWTYPE;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF p_confirm IS DISTINCT FROM true THEN RAISE EXCEPTION 'Explicit confirmation required' USING ERRCODE='22023'; END IF;
 c:=tw_billing_journal_fixture.require_parent_quote(p_org,p_account,p_quote);
 SELECT * INTO r FROM tw_billing_journal_fixture.invoice_reservations WHERE (org_id,account_id)=(p_org,p_account) FOR SHARE;
 IF NOT FOUND OR (r.principal_id,r.session_id,r.quote_id,r.contract_id,r.request_id) IS DISTINCT FROM (a,s,p_quote,c,p_request)
 THEN RAISE EXCEPTION 'Exact reserved invoice required' USING ERRCODE='42501'; END IF;
 RETURN tw_billing_review_fixture_api.invoice(p_org,p_account,p_quote,p_request,p_confirm);
END $body$;
REVOKE ALL ON FUNCTION tw_billing_review_fixture_api.invoice_reserve(uuid,uuid,uuid,uuid,boolean),tw_billing_review_fixture_api.invoice_load(uuid,uuid),tw_billing_review_fixture_api.journal_invoice(uuid,uuid,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT EXECUTE ON FUNCTION tw_billing_review_fixture_api.invoice_reserve(uuid,uuid,uuid,uuid,boolean),tw_billing_review_fixture_api.invoice_load(uuid,uuid),tw_billing_review_fixture_api.journal_invoice(uuid,uuid,uuid,uuid,boolean) TO tw_billing_review_fixture;
RESET ROLE;
DO $acl$
DECLARE t oid:='tw_billing_journal_fixture.invoice_reservations'::regclass; own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres'); fixture oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_billing_review_fixture'); f oid;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=t AND relowner=own AND relrowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=t)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','pg_read_all_data','pg_write_all_data') AND (has_table_privilege(r.oid,t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,t,'SELECT,INSERT,UPDATE,REFERENCES')))
 OR has_function_privilege(fixture,'tw_billing_journal_fixture.require_parent_quote(uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege(fixture,'tw_billing_review_fixture_api.quote(uuid,uuid,uuid,uuid,integer,integer,text)','EXECUTE')
 OR has_function_privilege(fixture,'tw_billing_review_fixture_api.invoice(uuid,uuid,uuid,uuid,boolean)','EXECUTE')
 THEN RAISE EXCEPTION 'Synthetic invoice journal boundary mismatch'; END IF;
 FOREACH f IN ARRAY ARRAY['tw_billing_review_fixture_api.invoice_reserve(uuid,uuid,uuid,uuid,boolean)'::regprocedure::oid,'tw_billing_review_fixture_api.invoice_load(uuid,uuid)'::regprocedure::oid,'tw_billing_review_fixture_api.journal_invoice(uuid,uuid,uuid,uuid,boolean)'::regprocedure::oid] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
  OR NOT has_function_privilege(fixture,f,'EXECUTE')
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee NOT IN (own,fixture) OR a.grantor<>own OR (a.grantee=fixture AND (a.privilege_type<>'EXECUTE' OR a.is_grantable))))
  OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','tw_billing_review_fixture') AND has_function_privilege(r.oid,f,'EXECUTE'))
  THEN RAISE EXCEPTION 'Synthetic invoice wrapper boundary mismatch'; END IF;
 END LOOP;
END $acl$;
COMMIT;
