-- Private disposable review only; requires verified standard billing foundation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR current_database()<>'postgres'
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND NOT rolsuper AND NOT rolbypassrls)
 OR EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_billing_private.billing_accounts)
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts)
 OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Inactive disposable payer review required'; END IF;
END $guard$;
-- An allocation is an explicit private sponsorship reference, not a group grant.
-- No allocation mutation API, customer consent, reassignment or paid entitlement yet.
CREATE TABLE tw_billing_private.group_allocations(
 org_id uuid NOT NULL,
 account_id uuid NOT NULL,
 group_id uuid NOT NULL UNIQUE,
 review_reference uuid NOT NULL UNIQUE,
 PRIMARY KEY(org_id,account_id,group_id),
 FOREIGN KEY(org_id,account_id) REFERENCES tw_billing_private.billing_accounts(org_id,id),
 FOREIGN KEY(org_id,group_id) REFERENCES tw_identity.groups(org_id,id)
);
-- Save the exact identity sets privately, not only their counts.
-- Later confirmation must recheck both sets; never return staff identities.
CREATE TABLE tw_billing_private.quote_scope_evidence(
 org_id uuid NOT NULL,
 account_id uuid NOT NULL,
 quote_id uuid NOT NULL PRIMARY KEY,
 group_ids uuid[] NOT NULL CHECK(cardinality(group_ids) BETWEEN 1 AND 1000 AND array_position(group_ids,NULL) IS NULL),
 staff_ids uuid[] NOT NULL CHECK(cardinality(staff_ids) BETWEEN 1 AND 10000 AND array_position(staff_ids,NULL) IS NULL),
 FOREIGN KEY(org_id,account_id,quote_id) REFERENCES tw_billing_private.quote_drafts(org_id,account_id,id)
);
DO $install$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['group_allocations','quote_scope_evidence'] LOOP
  EXECUTE format('ALTER TABLE tw_billing_private.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('REVOKE ALL ON TABLE tw_billing_private.%I FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin',t);
  EXECUTE format('CREATE TRIGGER immutable_row BEFORE UPDATE OR DELETE ON tw_billing_private.%I FOR EACH ROW EXECUTE FUNCTION tw_billing_private.reject_revision()',t);
  EXECUTE format('CREATE TRIGGER immutable_truncate BEFORE TRUNCATE ON tw_billing_private.%I FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.reject_revision()',t);
 END LOOP;
END $install$;

-- Only trusted private transaction review. The canonical actor validates live
-- session and account from transaction-local claims; no actor argument.
-- No public route or application-role EXECUTE is granted.
CREATE FUNCTION tw_billing_private.require_payer(p_org uuid,p_account uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER VOLATILE SET search_path='' AS $body$
DECLARE a uuid;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'Serializable billing transaction required' USING ERRCODE='25000';
 END IF;
 a:=tw_identity.actor();
 -- Same organization-first lock order as group membership writes.
 PERFORM 1 FROM tw_identity.organizations WHERE id=p_org AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM tw_billing_private.billing_accounts x
 JOIN tw_identity.memberships m ON (m.org_id,m.principal_id)=(x.org_id,x.payer_principal_id)
 JOIN tw_identity.principals p ON p.id=m.principal_id
 WHERE (x.org_id,x.id,x.payer_principal_id)=(p_org,p_account,a) AND m.status='active' AND p.state='active'
 FOR UPDATE OF x;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 RETURN a;
END $body$;

CREATE FUNCTION tw_billing_private.current_billing_scope(p_org uuid,p_account uuid,
 OUT group_ids uuid[], OUT staff_ids uuid[])
LANGUAGE plpgsql SECURITY INVOKER VOLATILE SET search_path='' AS $body$
BEGIN
 PERFORM tw_billing_private.require_payer(p_org,p_account);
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

CREATE FUNCTION tw_billing_private.create_review_quote(
 p_org uuid,p_account uuid,p_contract uuid,p_request uuid,p_database_gb integer,p_storage_tb integer,p_interval text
) RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER VOLATILE SET search_path='' AS $body$
DECLARE s record; c tw_billing_private.contract_snapshots%ROWTYPE; v tw_billing_private.standard_price_versions%ROWTYPE;
 q tw_billing_private.quote_drafts%ROWTYPE; e tw_billing_private.quote_scope_evidence%ROWTYPE; at_time timestamptz:=clock_timestamp();
BEGIN
 SELECT * INTO STRICT s FROM tw_billing_private.current_billing_scope(p_org,p_account);
 IF p_request IS NULL OR p_database_gb IS NULL OR p_database_gb NOT BETWEEN 0 AND 100000 OR p_storage_tb IS NULL OR p_storage_tb NOT BETWEEN 0 AND 100000
 OR p_interval IS NULL OR p_interval NOT IN ('monthly','annual') THEN RAISE EXCEPTION 'Invalid quote request' USING ERRCODE='22023'; END IF;
 SELECT * INTO c FROM tw_billing_private.contract_snapshots WHERE (org_id,account_id,id)=(p_org,p_account,p_contract);
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO q FROM tw_billing_private.quote_drafts WHERE (org_id,account_id,request_id)=(p_org,p_account,p_request);
 IF FOUND THEN
  SELECT * INTO e FROM tw_billing_private.quote_scope_evidence WHERE quote_id=q.id;
  IF NOT FOUND OR q.contract_id IS DISTINCT FROM p_contract OR q.additional_database_gb IS DISTINCT FROM p_database_gb
  OR q.managed_storage_tb IS DISTINCT FROM p_storage_tb OR q.billing_interval IS DISTINCT FROM p_interval
  OR q.expires_at<=at_time OR e.group_ids IS DISTINCT FROM s.group_ids OR e.staff_ids IS DISTINCT FROM s.staff_ids
  THEN RAISE EXCEPTION 'Quote request conflict or stale scope' USING ERRCODE='23514'; END IF;
  RETURN q.id;
 END IF;
 SELECT * INTO STRICT v FROM tw_billing_private.standard_price_versions WHERE version=c.pricing_version;
 INSERT INTO tw_billing_private.quote_drafts(org_id,account_id,contract_id,pricing_version,request_id,billable_members,additional_database_gb,managed_storage_tb,billing_interval,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months,created_at,expires_at)
 VALUES(p_org,p_account,p_contract,v.version,p_request,cardinality(s.staff_ids),p_database_gb,p_storage_tb,p_interval,v.base_cents,v.included_members,v.member_cents,v.included_database_gb,v.database_gb_cents,v.managed_tb_cents,v.annual_months,at_time,at_time+interval '15 minutes') RETURNING * INTO q;
 INSERT INTO tw_billing_private.quote_scope_evidence(org_id,account_id,quote_id,group_ids,staff_ids) VALUES(p_org,p_account,q.id,s.group_ids,s.staff_ids);
 RETURN q.id;
END $body$;

CREATE FUNCTION tw_billing_private.confirm_review_invoice(p_org uuid,p_account uuid,p_quote uuid,p_request uuid,p_confirm boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER VOLATILE SET search_path='' AS $body$
DECLARE s record; q tw_billing_private.quote_drafts%ROWTYPE; e tw_billing_private.quote_scope_evidence%ROWTYPE; i tw_billing_private.invoice_drafts%ROWTYPE;
BEGIN
 SELECT * INTO STRICT s FROM tw_billing_private.current_billing_scope(p_org,p_account);
 IF p_confirm IS DISTINCT FROM true OR p_request IS NULL THEN RAISE EXCEPTION 'Confirmation required' USING ERRCODE='22023'; END IF;
 SELECT * INTO q FROM tw_billing_private.quote_drafts WHERE (org_id,account_id,id)=(p_org,p_account,p_quote);
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO e FROM tw_billing_private.quote_scope_evidence WHERE quote_id=q.id;
 IF NOT FOUND OR q.expires_at<=clock_timestamp() OR e.group_ids IS DISTINCT FROM s.group_ids OR e.staff_ids IS DISTINCT FROM s.staff_ids
 OR q.billable_members<>cardinality(s.staff_ids) THEN RAISE EXCEPTION 'Quote stale or expired' USING ERRCODE='23514'; END IF;
 SELECT * INTO i FROM tw_billing_private.invoice_drafts WHERE (org_id,account_id,request_id)=(p_org,p_account,p_request);
 IF FOUND THEN
  IF i.quote_id IS DISTINCT FROM q.id THEN RAISE EXCEPTION 'Invoice request conflict' USING ERRCODE='23514'; END IF;
  RETURN i.id;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts WHERE quote_id=q.id) THEN RAISE EXCEPTION 'Quote already confirmed' USING ERRCODE='23514'; END IF;
 INSERT INTO tw_billing_private.invoice_drafts(org_id,account_id,quote_id,request_id) VALUES(p_org,p_account,q.id,p_request) RETURNING * INTO i;
 RETURN i.id;
END $body$;
REVOKE ALL ON FUNCTION tw_billing_private.require_payer(uuid,uuid),tw_billing_private.current_billing_scope(uuid,uuid),tw_billing_private.create_review_quote(uuid,uuid,uuid,uuid,integer,integer,text),tw_billing_private.confirm_review_invoice(uuid,uuid,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;

-- Reassert whole private schema, including every new routine, table and column.
DO $closed$
DECLARE own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres'); ns oid:='tw_billing_private'::regnamespace; denied text;
BEGIN
 IF EXISTS(SELECT 1 FROM tw_billing_private.group_allocations) OR EXISTS(SELECT 1 FROM tw_billing_private.quote_scope_evidence)
 OR (SELECT count(*) FROM pg_class WHERE relnamespace=ns AND relkind='r' AND relowner=own AND relrowsecurity)<>7
 OR (SELECT count(*) FROM pg_class WHERE relnamespace=ns AND relkind='r')<>7
 OR (SELECT count(*) FROM pg_proc WHERE pronamespace=ns AND proowner=own AND NOT prosecdef)<>5
 OR (SELECT count(*) FROM pg_proc WHERE pronamespace=ns)<>5
 OR EXISTS(SELECT 1 FROM pg_policy p JOIN pg_class c ON c.oid=p.polrelid WHERE c.relnamespace=ns)
 OR EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid WHERE r.rolname IN ('pg_read_all_data','pg_write_all_data'))
 THEN RAISE EXCEPTION 'Private payer boundary mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM pg_namespace n CROSS JOIN LATERAL aclexplode(coalesce(n.nspacl,acldefault('n',n.nspowner))) a WHERE n.oid=ns AND (a.grantee<>own OR a.grantor<>own))
 OR EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a WHERE c.relnamespace=ns AND c.relkind='r' AND (a.grantee<>own OR a.grantor<>own))
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_attribute x ON x.attrelid=c.oid CROSS JOIN LATERAL aclexplode(x.attacl) a WHERE c.relnamespace=ns AND c.relkind='r' AND (a.grantee<>own OR a.grantor<>own))
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.pronamespace=ns AND (a.grantee<>own OR a.grantor<>own))
 THEN RAISE EXCEPTION 'Unexpected explicit payer ACL'; END IF;
 SELECT r.rolname INTO denied FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','pg_read_all_data','pg_write_all_data')
 AND (has_schema_privilege(r.oid,ns,'USAGE,CREATE')
 OR EXISTS(SELECT 1 FROM pg_class c WHERE c.relnamespace=ns AND c.relkind='r' AND (has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')))
 OR EXISTS(SELECT 1 FROM pg_proc p WHERE p.pronamespace=ns AND has_function_privilege(r.oid,p.oid,'EXECUTE'))) ORDER BY r.rolname LIMIT 1;
 IF denied IS NOT NULL THEN RAISE EXCEPTION 'Unexpected payer privilege: %',denied; END IF;
END $closed$;
COMMIT;
