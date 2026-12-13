-- Review-only durable commercial foundation. Not a hosted migration or payment API.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres'
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('listen_addresses')<>'' OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND NOT rolsuper AND NOT rolbypassrls)
 OR to_regnamespace('tw_billing_private') IS NOT NULL
 OR EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 THEN RAISE EXCEPTION 'Fresh inactive disposable billing review required'; END IF;
END $guard$;
-- Keep outside tw_identity: do not silently change the D3 logical row attribution inventory.
CREATE SCHEMA tw_billing_private AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA tw_billing_private FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;

CREATE TABLE tw_billing_private.standard_price_versions(
 version text PRIMARY KEY CHECK(version ~ '^[0-9]{4}\.[0-9]{2}-standard-v[1-9][0-9]{0,5}$'),
 currency text NOT NULL CHECK(currency='USD'),
 base_cents integer NOT NULL CHECK(base_cents BETWEEN 0 AND 100000),
 included_members integer NOT NULL CHECK(included_members BETWEEN 1 AND 100000),
 member_cents integer NOT NULL CHECK(member_cents BETWEEN 0 AND 100000),
 included_database_gb integer NOT NULL CHECK(included_database_gb BETWEEN 1 AND 100000),
 database_gb_cents integer NOT NULL CHECK(database_gb_cents BETWEEN 0 AND 100000),
 managed_tb_cents integer NOT NULL CHECK(managed_tb_cents BETWEEN 0 AND 100000),
 annual_months integer NOT NULL CHECK(annual_months=12),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(version,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months)
);
INSERT INTO tw_billing_private.standard_price_versions
(version,currency,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months)
VALUES('2026.12-standard-v1','USD',2900,1,100,1,100,1000,12);

-- Private references only. No user-facing provisioning, no payment-derived access.
CREATE TABLE tw_billing_private.billing_accounts(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id) ON DELETE RESTRICT,
 payer_principal_id uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(org_id,id),
 FOREIGN KEY(org_id,payer_principal_id) REFERENCES tw_identity.memberships(org_id,principal_id) ON DELETE RESTRICT
);
CREATE TABLE tw_billing_private.contract_snapshots(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL,
 account_id uuid NOT NULL,
 pricing_version text NOT NULL REFERENCES tw_billing_private.standard_price_versions(version),
 review_reference uuid NOT NULL UNIQUE,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(org_id,account_id,id,pricing_version),
 FOREIGN KEY(org_id,account_id) REFERENCES tw_billing_private.billing_accounts(org_id,id) ON DELETE RESTRICT
);
-- Quote records are non-payable review drafts; quantities are not entitlement.
-- Versioned rates are matched by a composite FK, not supplied as trusted client data.
CREATE TABLE tw_billing_private.quote_drafts(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL,
 account_id uuid NOT NULL,
 contract_id uuid NOT NULL,
 pricing_version text NOT NULL,
 request_id uuid NOT NULL,
 billable_members integer NOT NULL CHECK(billable_members BETWEEN 1 AND 1000000000),
 additional_database_gb integer NOT NULL CHECK(additional_database_gb BETWEEN 0 AND 100000),
 managed_storage_tb integer NOT NULL CHECK(managed_storage_tb BETWEEN 0 AND 100000),
 billing_interval text NOT NULL CHECK(billing_interval IN ('monthly','annual')),
 base_cents integer NOT NULL,
 included_members integer NOT NULL,
 member_cents integer NOT NULL,
 included_database_gb integer NOT NULL,
 database_gb_cents integer NOT NULL,
 managed_tb_cents integer NOT NULL,
 annual_months integer NOT NULL,
 additional_members_cents bigint GENERATED ALWAYS AS (greatest(0,billable_members-included_members)::bigint*member_cents) STORED,
 database_cents bigint GENERATED ALWAYS AS (additional_database_gb::bigint*database_gb_cents) STORED,
 storage_cents bigint GENERATED ALWAYS AS (managed_storage_tb::bigint*managed_tb_cents) STORED,
 monthly_total_cents bigint GENERATED ALWAYS AS (base_cents::bigint+greatest(0,billable_members-included_members)::bigint*member_cents+additional_database_gb::bigint*database_gb_cents+managed_storage_tb::bigint*managed_tb_cents) STORED,
 interval_total_cents bigint GENERATED ALWAYS AS ((base_cents::bigint+greatest(0,billable_members-included_members)::bigint*member_cents+additional_database_gb::bigint*database_gb_cents+managed_storage_tb::bigint*managed_tb_cents)*(CASE billing_interval WHEN 'annual' THEN annual_months ELSE 1 END)) STORED,
 created_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL CHECK(expires_at>created_at AND expires_at<=created_at+interval '1 day'),
 UNIQUE(org_id,account_id,id),
 UNIQUE(org_id,account_id,request_id),
 FOREIGN KEY(org_id,account_id,contract_id,pricing_version) REFERENCES tw_billing_private.contract_snapshots(org_id,account_id,id,pricing_version),
 FOREIGN KEY(pricing_version,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months)
 REFERENCES tw_billing_private.standard_price_versions(version,base_cents,included_members,member_cents,included_database_gb,database_gb_cents,managed_tb_cents,annual_months)
);
CREATE TABLE tw_billing_private.invoice_drafts(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL,
 account_id uuid NOT NULL,
 quote_id uuid NOT NULL UNIQUE,
 request_id uuid NOT NULL,
 state text NOT NULL DEFAULT 'review-draft' CHECK(state='review-draft'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(org_id,account_id,request_id),
 FOREIGN KEY(org_id,account_id,quote_id) REFERENCES tw_billing_private.quote_drafts(org_id,account_id,id)
);
-- No checkout, payment, fulfillment, active subscription or quota write function.
CREATE FUNCTION tw_billing_private.reject_revision() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $body$
BEGIN RAISE EXCEPTION 'Immutable billing review record' USING ERRCODE='23514'; END
$body$;
REVOKE ALL ON FUNCTION tw_billing_private.reject_revision() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
DO $install$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['standard_price_versions','billing_accounts','contract_snapshots','quote_drafts','invoice_drafts'] LOOP
  EXECUTE format('ALTER TABLE tw_billing_private.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('REVOKE ALL ON TABLE tw_billing_private.%I FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin',t);
  EXECUTE format('CREATE TRIGGER immutable_row BEFORE UPDATE OR DELETE ON tw_billing_private.%I FOR EACH ROW EXECUTE FUNCTION tw_billing_private.reject_revision()',t);
  EXECUTE format('CREATE TRIGGER immutable_truncate BEFORE TRUNCATE ON tw_billing_private.%I FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.reject_revision()',t);
 END LOOP;
END $install$;
DO $invariants$
DECLARE owner_oid oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres');
        ns_oid oid:=(SELECT oid FROM pg_namespace WHERE nspname='tw_billing_private');
        denied_role text;
BEGIN
 IF (SELECT count(*) FROM tw_billing_private.standard_price_versions)<>1
 OR EXISTS(SELECT 1 FROM tw_billing_private.billing_accounts) OR EXISTS(SELECT 1 FROM tw_billing_private.contract_snapshots)
 OR EXISTS(SELECT 1 FROM tw_billing_private.quote_drafts) OR EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts)
 THEN RAISE EXCEPTION 'Unexpected billing review rows'; END IF;
 IF (SELECT count(*) FROM pg_class c WHERE c.relnamespace=ns_oid AND c.relkind='r')<>5
 OR (SELECT count(*) FROM pg_class c WHERE c.relnamespace=ns_oid AND c.relkind='r' AND c.relrowsecurity AND c.relowner=owner_oid)<>5
 OR EXISTS(SELECT 1 FROM pg_policy p JOIN pg_class c ON c.oid=p.polrelid WHERE c.relnamespace=ns_oid)
 THEN RAISE EXCEPTION 'Billing ownership or RLS mismatch'; END IF;

 -- PG17 predefined all-data roles have implicit schema/table permissions.
 -- They are not application roles. Do not grant them or permit membership.
 IF (SELECT count(*) FROM pg_roles WHERE rolname IN ('pg_read_all_data','pg_write_all_data') AND NOT (rolcanlogin OR rolsuper OR rolbypassrls))<>2
 OR EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid WHERE r.rolname IN ('pg_read_all_data','pg_write_all_data'))
 THEN RAISE EXCEPTION 'Predefined all-data roles must remain unassigned'; END IF;

 -- Check explicit ACLs independently, including PUBLIC (OID 0), predefined
 -- roles, column grants and routines. Only the installer may own/grant here.
 IF EXISTS(SELECT 1 FROM pg_namespace n CROSS JOIN LATERAL aclexplode(coalesce(n.nspacl,acldefault('n',n.nspowner))) a WHERE n.oid=ns_oid AND (a.grantee<>owner_oid OR a.grantor<>owner_oid))
 OR EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a WHERE c.relnamespace=ns_oid AND c.relkind='r' AND (a.grantee<>owner_oid OR a.grantor<>owner_oid))
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_attribute x ON x.attrelid=c.oid CROSS JOIN LATERAL aclexplode(x.attacl) a WHERE c.relnamespace=ns_oid AND c.relkind='r' AND (a.grantee<>owner_oid OR a.grantor<>owner_oid))
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.pronamespace=ns_oid AND (p.proowner<>owner_oid OR a.grantee<>owner_oid OR a.grantor<>owner_oid))
 THEN RAISE EXCEPTION 'Unexpected explicit billing ACL'; END IF;

 -- Effective checks still cover every non-superuser other than the installer
 -- and the two unassigned built-in data roles. No application-role exception.
 SELECT r.rolname INTO denied_role FROM pg_roles r
 WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','pg_read_all_data','pg_write_all_data')
 AND (has_schema_privilege(r.oid,ns_oid,'USAGE,CREATE')
 OR EXISTS(SELECT 1 FROM pg_class c WHERE c.relnamespace=ns_oid AND c.relkind='r' AND (has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')))
 OR EXISTS(SELECT 1 FROM pg_proc p WHERE p.pronamespace=ns_oid AND has_function_privilege(r.oid,p.oid,'EXECUTE')))
 ORDER BY r.rolname LIMIT 1;
 IF denied_role IS NOT NULL THEN RAISE EXCEPTION 'Unexpected effective billing privilege: %',denied_role; END IF;
END $invariants$;
COMMIT;
