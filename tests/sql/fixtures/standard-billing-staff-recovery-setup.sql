-- Disposable-only continuation after the verified 84-source checkpoint.
-- A per-organization version row makes group-grant changes visible to serializable
-- transactions that took a snapshot before an insertion/deletion/update commits.
-- This is not a hosted migration or a complete staff eligibility fence.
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
 OR to_regnamespace('tw_billing_staff_fixture') IS NOT NULL
 OR (SELECT count(*) FROM auth.users)<>3 OR (SELECT count(*) FROM auth.sessions)<>1
 OR (SELECT count(*) FROM tw_billing_private.billing_accounts)<>1
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Fixed disposable staff fence required'; END IF;
END $guard$;

SET LOCAL ROLE postgres;
CREATE SCHEMA tw_billing_staff_fixture AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA tw_billing_staff_fixture FROM PUBLIC;
CREATE TABLE tw_billing_staff_fixture.revision(org_id uuid PRIMARY KEY, revision bigint NOT NULL CHECK(revision>=0));
ALTER TABLE tw_billing_staff_fixture.revision ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_staff_fixture.revision FROM PUBLIC;
INSERT INTO tw_billing_staff_fixture.revision(org_id,revision) SELECT id,0 FROM tw_identity.organizations;
CREATE FUNCTION tw_billing_staff_fixture.bump() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE target uuid;
BEGIN
 IF current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' THEN RAISE EXCEPTION 'Synthetic staff fence only' USING ERRCODE='42501'; END IF;
 IF TG_OP='UPDATE' AND OLD.org_id IS DISTINCT FROM NEW.org_id THEN RAISE EXCEPTION 'Synthetic cross-org update unsupported' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN target:=OLD.org_id; ELSE target:=NEW.org_id; END IF;
 UPDATE tw_billing_staff_fixture.revision SET revision=revision+1 WHERE org_id=target;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic staff fence unavailable' USING ERRCODE='42501'; END IF;
 RETURN NULL;
END $body$;
REVOKE ALL ON FUNCTION tw_billing_staff_fixture.bump() FROM PUBLIC,anon,authenticated,service_role,authenticator,tw_billing_review_fixture,supabase_auth_admin;
CREATE TRIGGER tw_billing_fixture_staff_revision AFTER INSERT OR UPDATE OR DELETE ON tw_identity.group_grants FOR EACH ROW EXECUTE FUNCTION tw_billing_staff_fixture.bump();
CREATE OR REPLACE FUNCTION tw_billing_private.current_billing_scope(p_org uuid,p_account uuid,
 OUT group_ids uuid[], OUT staff_ids uuid[])
LANGUAGE plpgsql SECURITY INVOKER VOLATILE SET search_path='' AS $body$
BEGIN
 PERFORM tw_billing_private.require_payer(p_org,p_account);
 PERFORM 1 FROM tw_billing_staff_fixture.revision WHERE org_id=p_org FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic staff fence unavailable' USING ERRCODE='42501'; END IF;
 -- Explicit active/paused sponsored groups; an archived allocation blocks
 -- new drafts until an authorized allocation lifecycle is implemented.
 IF EXISTS(SELECT 1 FROM tw_billing_private.group_allocations x JOIN tw_identity.groups g
 ON (g.org_id,g.id)=(x.org_id,x.group_id)
 WHERE (x.org_id,x.account_id)=(p_org,p_account) AND g.status NOT IN ('active','paused'))
 THEN RAISE EXCEPTION 'Allocation review required' USING ERRCODE='23514'; END IF;
 SELECT coalesce(array_agg(q.group_id ORDER BY q.group_id),ARRAY[]::uuid[]) INTO group_ids
 FROM (SELECT x.group_id FROM tw_billing_private.group_allocations x WHERE (x.org_id,x.account_id)=(p_org,p_account) ORDER BY x.group_id LIMIT 1001) q;
 IF cardinality(group_ids) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Unsupported sponsored group count' USING ERRCODE='23514'; END IF;
 -- All eligible explicit access-holding roles count once per payer. A payer
 -- with no group grant does not become staff or acquire access by paying.
 SELECT coalesce(array_agg(q.principal_id ORDER BY q.principal_id),ARRAY[]::uuid[]) INTO staff_ids
 FROM (
  SELECT DISTINCT r.principal_id
  FROM tw_identity.group_grants r
  JOIN tw_identity.memberships m ON (m.org_id,m.principal_id)=(r.org_id,r.principal_id)
  JOIN tw_identity.principals p ON p.id=m.principal_id
  JOIN auth.users u ON u.id=p.id
  WHERE r.org_id=p_org AND r.group_id=ANY(group_ids)
  AND r.preset IN ('Owner','Manager','Processor','Approver','Viewer')
  AND m.status='active' AND p.state='active' AND u.deleted_at IS NULL
  AND u.email IS NOT NULL AND u.email_confirmed_at IS NOT NULL AND NOT u.is_anonymous
  AND (u.banned_until IS NULL OR u.banned_until<now())
  ORDER BY r.principal_id LIMIT 10001
 ) q;
 IF cardinality(staff_ids) NOT BETWEEN 1 AND 10000 THEN RAISE EXCEPTION 'Unsupported billable staff count' USING ERRCODE='23514'; END IF;
END $body$;

-- Read-only historical outcome. A missing row is not proof of rollback:
-- the original request might not yet have committed. Never return a payable
-- state or imply that a historical quote remains eligible for confirmation.
CREATE FUNCTION tw_billing_review_fixture_api.reconcile(p_org uuid,p_account uuid,p_request uuid,p_kind text,p_contract uuid,p_db integer,p_tb integer,p_interval text,p_quote uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE q tw_billing_private.quote_drafts%ROWTYPE; i tw_billing_private.invoice_drafts%ROWTYPE; result_id uuid;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 PERFORM tw_billing_private.require_payer(p_org,p_account);
 IF p_request IS NULL THEN RAISE EXCEPTION 'Invalid review request' USING ERRCODE='22023'; END IF;
 IF p_kind='quote' AND p_contract IS NOT NULL AND p_db BETWEEN 0 AND 100000 AND p_tb BETWEEN 0 AND 100000 AND p_interval IN ('monthly','annual') AND p_quote IS NULL THEN
  SELECT * INTO q FROM tw_billing_private.quote_drafts WHERE (org_id,account_id,request_id)=(p_org,p_account,p_request);
  IF FOUND THEN
   IF q.contract_id IS DISTINCT FROM p_contract OR q.additional_database_gb IS DISTINCT FROM p_db OR q.managed_storage_tb IS DISTINCT FROM p_tb OR q.billing_interval IS DISTINCT FROM p_interval THEN RAISE EXCEPTION 'Review request conflict' USING ERRCODE='23514'; END IF;
   result_id:=q.id;
  END IF;
 ELSIF p_kind='confirm-invoice' AND p_quote IS NOT NULL AND p_contract IS NULL AND p_db IS NULL AND p_tb IS NULL AND p_interval IS NULL THEN
  SELECT * INTO i FROM tw_billing_private.invoice_drafts WHERE (org_id,account_id,request_id)=(p_org,p_account,p_request);
  IF FOUND THEN
   IF i.quote_id IS DISTINCT FROM p_quote OR i.state IS DISTINCT FROM 'review-draft' THEN RAISE EXCEPTION 'Review request conflict' USING ERRCODE='23514'; END IF;
   result_id:=i.id;
  END IF;
 ELSE RAISE EXCEPTION 'Invalid review request' USING ERRCODE='22023';
 END IF;
 RETURN jsonb_build_object('kind',p_kind,'organizationId',p_org,'accountId',p_account,'requestId',p_request,'status',CASE WHEN result_id IS NULL THEN 'not-observed' ELSE 'committed-review-draft' END,'draftId',result_id,'payable',false);
END $body$;
REVOKE ALL ON FUNCTION tw_billing_review_fixture_api.reconcile(uuid,uuid,uuid,text,uuid,integer,integer,text,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT EXECUTE ON FUNCTION tw_billing_review_fixture_api.reconcile(uuid,uuid,uuid,text,uuid,integer,integer,text,uuid) TO tw_billing_review_fixture;
RESET ROLE;
DO $acl$
DECLARE ns oid:='tw_billing_staff_fixture'::regnamespace; f oid:='tw_billing_review_fixture_api.reconcile(uuid,uuid,uuid,text,uuid,integer,integer,text,uuid)'::regprocedure; own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres'); fixture oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_billing_review_fixture');
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND prosecdef)
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee NOT IN (own,fixture) OR a.grantor<>own OR (a.grantee=fixture AND (a.privilege_type<>'EXECUTE' OR a.is_grantable))))
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','tw_billing_review_fixture','pg_read_all_data','pg_write_all_data') AND has_function_privilege(r.oid,f,'EXECUTE'))
 OR has_schema_privilege('tw_billing_review_fixture',ns,'USAGE,CREATE')
 OR has_table_privilege('tw_billing_review_fixture','tw_billing_staff_fixture.revision','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 OR has_function_privilege('tw_billing_review_fixture','tw_billing_staff_fixture.bump()','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid OR r.oid=m.member WHERE r.rolname='tw_billing_review_fixture')
 THEN RAISE EXCEPTION 'Synthetic staff or recovery ACL mismatch'; END IF;
END $acl$;
COMMIT;
