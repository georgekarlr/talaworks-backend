-- 13D20A: private organization invoice and confirmed settlement boundary.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
SET LOCAL timezone='UTC';
CREATE SCHEMA tw_billing_private;
REVOKE ALL ON SCHEMA tw_billing_private FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TABLE tw_billing_private.organization_invoices(
 invoice_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 payer_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 request_key uuid NOT NULL UNIQUE,
 pricing_version text NOT NULL DEFAULT '2026.12-org-v8' CHECK(pricing_version='2026.12-org-v8'),
 billable_members integer NOT NULL CHECK(billable_members>=1),
 additional_database_gb integer NOT NULL CHECK(additional_database_gb BETWEEN 0 AND 100000),
 managed_storage_tb integer NOT NULL CHECK(managed_storage_tb BETWEEN 0 AND 1000),
 period_start timestamptz NOT NULL,
 period_end timestamptz NOT NULL,
 interval_months integer NOT NULL CHECK(interval_months IN (1,12)),
 usd_minor bigint GENERATED ALWAYS AS ((2900::bigint+(billable_members-1)::bigint*100+additional_database_gb::bigint*100+managed_storage_tb::bigint*1000)*interval_months) STORED,
 payable_currency text NOT NULL CHECK(payable_currency='PHP'),
 payable_minor bigint NOT NULL CHECK(payable_minor BETWEEN 1 AND 9007199254740991),
 approved_quote_reference text NOT NULL CHECK(approved_quote_reference~'^[A-Za-z0-9._:-]{1,160}$'),
 merchant_reference text NOT NULL CHECK(merchant_reference~'^[A-Za-z0-9._:-]{1,160}$'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(period_end>period_start),
 UNIQUE(org_id,period_start),
 UNIQUE(invoice_id,org_id)
);
CREATE TABLE tw_billing_private.organization_payment_receipts(
 invoice_id uuid PRIMARY KEY REFERENCES tw_billing_private.organization_invoices(invoice_id),
 provider text NOT NULL CHECK(provider='paymongo'),
 merchant_reference text NOT NULL,
 provider_payment_id text NOT NULL CHECK(provider_payment_id~'^[A-Za-z0-9._:-]{1,160}$'),
 provider_checkout_id text NOT NULL CHECK(provider_checkout_id~'^[A-Za-z0-9._:-]{1,160}$'),
 provider_event_id text NOT NULL CHECK(provider_event_id~'^[A-Za-z0-9._:-]{1,160}$'),
 paid_minor bigint NOT NULL CHECK(paid_minor>0),
 currency text NOT NULL CHECK(currency='PHP'),
 paid_at timestamptz NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(provider,merchant_reference,provider_payment_id),
 UNIQUE(provider,merchant_reference,provider_checkout_id),
 UNIQUE(provider,merchant_reference,provider_event_id)
);
CREATE TABLE tw_billing_private.organization_entitlement(
 org_id uuid PRIMARY KEY REFERENCES tw_identity.organizations(id),
 invoice_id uuid NOT NULL UNIQUE REFERENCES tw_billing_private.organization_payment_receipts(invoice_id),
 FOREIGN KEY(invoice_id,org_id) REFERENCES tw_billing_private.organization_invoices(invoice_id,org_id)
);
ALTER TABLE tw_billing_private.organization_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_billing_private.organization_payment_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_billing_private.organization_entitlement ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_billing_private FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE FUNCTION tw_billing_private.deny_invoice_history_change()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN RAISE EXCEPTION 'Invoice and payment history immutable' USING errcode='42501';END $f$;
CREATE TRIGGER invoice_history_immutable BEFORE UPDATE OR DELETE ON tw_billing_private.organization_invoices FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
CREATE TRIGGER receipt_history_immutable BEFORE UPDATE OR DELETE ON tw_billing_private.organization_payment_receipts FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
CREATE TRIGGER invoice_no_truncate BEFORE TRUNCATE ON tw_billing_private.organization_invoices FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
CREATE TRIGGER receipt_no_truncate BEFORE TRUNCATE ON tw_billing_private.organization_payment_receipts FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
CREATE TRIGGER entitlement_no_truncate BEFORE TRUNCATE ON tw_billing_private.organization_entitlement FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
-- Only an authorized database administrator may register a real approved
-- quote. The PHP amount is deliberately not inferred from the USD list price;
-- the reference must identify an independently approved locked amount/terms.
-- No public checkout route or invoice is created by this migration.
CREATE FUNCTION tw_billing_private.issue_approved_organization_invoice(
 p_org uuid,p_payer uuid,p_key uuid,p_database_gb integer,p_managed_tb integer,
 p_period_start timestamptz,p_months integer,p_payable_minor bigint,p_quote_ref text,p_merchant_ref text)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $f$
DECLARE n integer;v tw_billing_private.organization_invoices%rowtype;ends timestamptz;
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 IF p_org IS NULL OR p_payer IS NULL OR p_key IS NULL OR p_period_start IS NULL OR p_months IS NULL OR p_months NOT IN (1,12) OR p_period_start>clock_timestamp()+interval '31 days' OR p_period_start<clock_timestamp()-interval '31 days' THEN RAISE EXCEPTION 'Invalid invoice scope' USING errcode='22023';END IF;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=p_org AND o.owner_id=p_payer AND o.status='active' AND m.status='active' FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payer unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=p_org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota unavailable' USING errcode='42501';END IF;
 ends:=p_period_start+make_interval(months=>p_months);
 SELECT * INTO v FROM tw_billing_private.organization_invoices WHERE request_key=p_key;
 IF FOUND THEN
  IF (v.org_id,v.payer_id,v.additional_database_gb,v.managed_storage_tb,v.period_start,v.interval_months,v.payable_minor,v.approved_quote_reference,v.merchant_reference) IS DISTINCT FROM (p_org,p_payer,p_database_gb,p_managed_tb,p_period_start,p_months,p_payable_minor,p_quote_ref,p_merchant_ref) THEN RAISE EXCEPTION 'Invoice request conflict' USING errcode='40001';END IF;
  RETURN v.invoice_id;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices i WHERE i.org_id=p_org AND i.period_start<ends AND i.period_end>p_period_start) THEN RAISE EXCEPTION 'Overlapping invoice period' USING errcode='40001';END IF;
 SELECT count(DISTINCT principal_id)::integer INTO n FROM tw_identity.memberships WHERE org_id=p_org AND status='active';
 IF n<1 THEN RAISE EXCEPTION 'No eligible payer' USING errcode='42501';END IF;
 INSERT INTO tw_billing_private.organization_invoices(org_id,payer_id,request_key,billable_members,additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,payable_currency,payable_minor,approved_quote_reference,merchant_reference)
 VALUES(p_org,p_payer,p_key,n,p_database_gb,p_managed_tb,p_period_start,ends,p_months,'PHP',p_payable_minor,p_quote_ref,p_merchant_ref) RETURNING invoice_id INTO v.invoice_id;
 RETURN v.invoice_id;
END $f$;
-- Trusted administrative confirmation only, NOT a provider verifier.
-- Call only after independent merchant/payment/checkout/event/amount
-- verification. No client path or webhook grants exist. Matching evidence
-- and the invoice are consumed atomically; no capacity grant on redirect.
CREATE FUNCTION tw_billing_private.post_confirmed_organization_payment(
 p_invoice uuid,p_merchant_ref text,p_payment_id text,p_checkout_id text,p_event_id text,p_paid_minor bigint,p_currency text,p_paid_at timestamptz)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
DECLARE i tw_billing_private.organization_invoices%rowtype;r tw_billing_private.organization_payment_receipts%rowtype;prior_end timestamptz;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations WHERE id=i.org_id FOR UPDATE;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=i.org_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF p_merchant_ref IS DISTINCT FROM i.merchant_reference OR p_paid_minor IS DISTINCT FROM i.payable_minor OR p_currency IS DISTINCT FROM i.payable_currency OR p_paid_at IS NULL OR p_paid_at<i.created_at OR p_paid_at>clock_timestamp() THEN RAISE EXCEPTION 'Payment evidence mismatch' USING errcode='22023';END IF;
 SELECT * INTO r FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=p_invoice;
 IF FOUND THEN
  IF (r.merchant_reference,r.provider_payment_id,r.provider_checkout_id,r.provider_event_id,r.paid_minor,r.currency,r.paid_at) IS DISTINCT FROM (p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at) THEN RAISE EXCEPTION 'Payment receipt conflict' USING errcode='40001';END IF;
  RETURN p_invoice;
 END IF;
 -- Current-term fulfillment only. Future/expired terms need explicit
 -- reconciliation; a late event cannot overwrite a newer entitlement.
 IF i.period_start>clock_timestamp() OR i.period_end<=clock_timestamp() THEN RAISE EXCEPTION 'Payment term needs reconciliation' USING errcode='40001';END IF;
 SELECT old.period_end INTO prior_end FROM tw_billing_private.organization_entitlement e JOIN tw_billing_private.organization_invoices old ON old.invoice_id=e.invoice_id WHERE e.org_id=i.org_id;
 IF prior_end IS NOT NULL AND prior_end>i.period_start THEN RAISE EXCEPTION 'Entitlement term conflict' USING errcode='40001';END IF;
 INSERT INTO tw_billing_private.organization_payment_receipts(invoice_id,provider,merchant_reference,provider_payment_id,provider_checkout_id,provider_event_id,paid_minor,currency,paid_at)
 VALUES(p_invoice,'paymongo',p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at);
 INSERT INTO tw_billing_private.organization_entitlement(org_id,invoice_id) VALUES(i.org_id,p_invoice)
 ON CONFLICT(org_id) DO UPDATE SET invoice_id=excluded.invoice_id;
 -- Set the exact purchased amount, never add it repeatedly. Do not enable
 -- hard enforcement, file capacity, billing status or deletion here.
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=i.additional_database_gb WHERE org_id=i.org_id;
 RETURN p_invoice;
END $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_billing_private FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Owner-only additive projection through existing organization detail;
-- preserve all existing role/permission behavior and old client keys.
CREATE OR REPLACE FUNCTION tw_identity.org_detail(p_org uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); o jsonb; owns boolean; creates boolean;
begin
 o:=tw_identity.org_projection(p_org,a); owns:=(o->>'ownerPrincipalId')=a::text;
 select can_create_groups into creates from tw_identity.memberships where org_id=p_org and principal_id=a;
 return jsonb_build_object('organization',o,'permissions',jsonb_build_object('isActiveOwner',owns,'canManageOrgSettings',owns,'canManageDirectory',owns,'canCreateGroups',owns or creates,'canManageRetentionFloor',owns))
 || CASE WHEN owns AND o->>'status'='active' AND EXISTS(SELECT 1 FROM tw_identity.memberships m WHERE m.org_id=p_org AND m.principal_id=a AND m.status='active')
 THEN jsonb_build_object('databaseCapacity',tw_identity.organization_database_capacity_v1(p_org)) ELSE '{}'::jsonb END;
end $function$

