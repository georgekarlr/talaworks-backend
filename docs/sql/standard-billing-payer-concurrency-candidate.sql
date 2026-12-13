-- Disposable continuation only: protect payer membership against a stale serializable snapshot.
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
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Inactive disposable payer concurrency review required'; END IF;
END $guard$;
-- Organization lock alone does not refresh a serializable snapshot. Lock the
-- actual payer membership and principal rows too, so a concurrent update of
-- either conflicts rather than authorizing from the earlier row version.
CREATE OR REPLACE FUNCTION tw_billing_private.require_payer(p_org uuid,p_account uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER VOLATILE SET search_path='' AS $body$
DECLARE a uuid;
BEGIN
 IF current_setting('transaction_isolation')<>'serializable' THEN
  RAISE EXCEPTION 'Serializable billing transaction required' USING ERRCODE='25000';
 END IF;
 a:=tw_identity.actor();
 PERFORM 1 FROM tw_identity.organizations WHERE id=p_org AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM tw_billing_private.billing_accounts x
 JOIN tw_identity.memberships m ON (m.org_id,m.principal_id)=(x.org_id,x.payer_principal_id)
 JOIN tw_identity.principals p ON p.id=m.principal_id
 WHERE (x.org_id,x.id,x.payer_principal_id)=(p_org,p_account,a) AND m.status='active' AND p.state='active'
 FOR UPDATE OF x FOR SHARE OF m,p;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 RETURN a;
END $body$;
REVOKE ALL ON FUNCTION tw_billing_private.require_payer(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
DO $closed$
DECLARE f oid:='tw_billing_private.require_payer(uuid,uuid)'::regprocedure; own oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres');
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=own AND NOT prosecdef)
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND (a.grantee<>own OR a.grantor<>own))
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname<>'postgres' AND has_function_privilege(r.oid,f,'EXECUTE'))
 THEN RAISE EXCEPTION 'Payer concurrency function boundary mismatch'; END IF;
END $closed$;
COMMIT;
