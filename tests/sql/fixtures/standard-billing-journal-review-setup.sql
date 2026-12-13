-- Scratch-only append-only reservation journal. One slot per account in this
-- experiment; no reset, rotation, session transfer, serving API or payment.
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
 OR to_regnamespace('tw_billing_journal_fixture') IS NOT NULL
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable recovery journal required'; END IF;
END $guard$;


SET LOCAL ROLE postgres;
CREATE SCHEMA tw_billing_journal_fixture AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA tw_billing_journal_fixture FROM PUBLIC;
CREATE TABLE tw_billing_journal_fixture.reservations(
 org_id uuid NOT NULL, account_id uuid NOT NULL, principal_id uuid NOT NULL,
 session_id uuid NOT NULL, request_id uuid NOT NULL,
 command jsonb NOT NULL CHECK(jsonb_typeof(command)='object' AND octet_length(command::text)<=4096),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(org_id,account_id),
 FOREIGN KEY(org_id,account_id) REFERENCES tw_billing_private.billing_accounts(org_id,id),
 FOREIGN KEY(principal_id) REFERENCES tw_identity.principals(id)
);
ALTER TABLE tw_billing_journal_fixture.reservations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_journal_fixture.reservations FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE TRIGGER immutable_row BEFORE UPDATE OR DELETE ON tw_billing_journal_fixture.reservations FOR EACH ROW EXECUTE FUNCTION tw_billing_private.reject_revision();
CREATE TRIGGER immutable_truncate BEFORE TRUNCATE ON tw_billing_journal_fixture.reservations FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.reject_revision();
-- Strict typed parameters, canonical command, no caller-supplied identity.
CREATE FUNCTION tw_billing_review_fixture_api.journal_reserve(p_org uuid,p_account uuid,p_request uuid,p_kind text,p_contract uuid,p_db integer,p_tb integer,p_interval text,p_quote uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; cmd jsonb; prior tw_billing_journal_fixture.reservations%ROWTYPE; outcome jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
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
-- Recover original parameters from committed storage, not from browser state.
-- Historical outcome is derived from immutable drafts; this lookup never submits.
CREATE FUNCTION tw_billing_review_fixture_api.journal_load(p_org uuid,p_account uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid; s uuid; r tw_billing_journal_fixture.reservations%ROWTYPE; c jsonb; outcome jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 a:=tw_billing_private.require_payer(p_org,p_account);
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 SELECT * INTO r FROM tw_billing_journal_fixture.reservations WHERE (org_id,account_id)=(p_org,p_account);
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF (r.principal_id,r.session_id) IS DISTINCT FROM (a,s) THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 c:=r.command;
 outcome:=tw_billing_review_fixture_api.reconcile(p_org,p_account,r.request_id,c->>'kind',(c->>'contractId')::uuid,(c->>'additionalDatabaseGb')::integer,(c->>'managedStorageTb')::integer,c->>'interval',(c->>'quoteId')::uuid);
 RETURN jsonb_build_object('command',c,'outcome',outcome);
END $body$;
REVOKE ALL ON FUNCTION tw_billing_review_fixture_api.journal_reserve(uuid,uuid,uuid,text,uuid,integer,integer,text,uuid),tw_billing_review_fixture_api.journal_load(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT EXECUTE ON FUNCTION tw_billing_review_fixture_api.journal_reserve(uuid,uuid,uuid,text,uuid,integer,integer,text,uuid),tw_billing_review_fixture_api.journal_load(uuid,uuid) TO tw_billing_review_fixture;
RESET ROLE;
DO $acl$
DECLARE ns oid:='tw_billing_journal_fixture'::regnamespace; t oid:='tw_billing_journal_fixture.reservations'::regclass; own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres'); fixture oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_billing_review_fixture'); f oid;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=t AND relowner=own AND relrowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=t)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','pg_read_all_data','pg_write_all_data') AND (has_schema_privilege(r.oid,ns,'USAGE,CREATE') OR has_table_privilege(r.oid,t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,t,'SELECT,INSERT,UPDATE,REFERENCES')))
 OR EXISTS(SELECT 1 FROM tw_billing_journal_fixture.reservations)
 THEN RAISE EXCEPTION 'Synthetic journal table boundary mismatch'; END IF;
 FOREACH f IN ARRAY ARRAY['tw_billing_review_fixture_api.journal_reserve(uuid,uuid,uuid,text,uuid,integer,integer,text,uuid)'::regprocedure::oid,'tw_billing_review_fixture_api.journal_load(uuid,uuid)'::regprocedure::oid] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee NOT IN (own,fixture) OR a.grantor<>own OR (a.grantee=fixture AND (a.privilege_type<>'EXECUTE' OR a.is_grantable))))
  OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','tw_billing_review_fixture') AND has_function_privilege(r.oid,f,'EXECUTE'))
  THEN RAISE EXCEPTION 'Synthetic journal function boundary mismatch'; END IF;
 END LOOP;
END $acl$;
COMMIT;
