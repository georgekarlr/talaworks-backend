-- 13D21E.3 REVIEW CANDIDATE ONLY; do not apply or grant.
-- Requires installed 13D21C core and reviewed/installed E.1–E.2 schema.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
LOCK TABLE tw_billing_private.organization_payment_receipts IN ACCESS EXCLUSIVE MODE;
ALTER TABLE tw_billing_private.organization_payment_receipts ALTER COLUMN provider_event_id DROP NOT NULL;
ALTER TABLE tw_billing_private.organization_payment_receipts ADD COLUMN evidence_source text NOT NULL DEFAULT 'event-reference';
ALTER TABLE tw_billing_private.organization_payment_receipts ADD CONSTRAINT payment_evidence_source_v1 CHECK(
 (evidence_source='event-reference' AND provider_event_id IS NOT NULL) OR
 (evidence_source='provider-readback' AND provider_event_id IS NULL)
);
-- Historical event references are preserved without asserting their origin.
CREATE TABLE tw_billing_private.organization_payment_event_reference_v1(
 invoice_id uuid PRIMARY KEY REFERENCES tw_billing_private.organization_payment_receipts(invoice_id),
 merchant_reference text NOT NULL,
 event_id text NOT NULL CHECK(event_id~'^[A-Za-z0-9._:-]{1,160}$'),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(merchant_reference,event_id)
);
ALTER TABLE tw_billing_private.organization_payment_event_reference_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_private.organization_payment_event_reference_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
INSERT INTO tw_billing_private.organization_payment_event_reference_v1(invoice_id,merchant_reference,event_id)
 SELECT invoice_id,merchant_reference,provider_event_id FROM tw_billing_private.organization_payment_receipts;
CREATE TRIGGER payment_event_reference_immutable BEFORE UPDATE OR DELETE ON tw_billing_private.organization_payment_event_reference_v1 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
CREATE TRIGGER payment_event_reference_no_truncate BEFORE TRUNCATE ON tw_billing_private.organization_payment_event_reference_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();

-- Shared transaction: same immutable receipt identity, no duplicate quota.
CREATE OR REPLACE FUNCTION tw_billing_private.apply_confirmed_payment_v4(p_invoice uuid, p_merchant_ref text, p_payment_id text, p_checkout_id text, p_event_id text, p_paid_minor bigint, p_currency text, p_paid_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE i tw_billing_private.organization_invoices%rowtype;r tw_billing_private.organization_payment_receipts%rowtype;prior_end timestamptz;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 IF p_payment_id IS NULL OR p_payment_id!~'^pay_[A-Za-z0-9_-]{1,150}$' OR p_checkout_id IS NULL OR p_checkout_id!~'^cs_[A-Za-z0-9_-]{1,150}$' OR (p_event_id IS NOT NULL AND p_event_id!~'^evt_[A-Za-z0-9_-]{1,150}$') THEN RAISE EXCEPTION 'Invalid payment identity' USING errcode='22023';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations WHERE id=i.org_id FOR UPDATE;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=i.org_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF p_merchant_ref IS DISTINCT FROM i.merchant_reference OR p_paid_minor IS DISTINCT FROM i.payable_minor OR p_currency IS DISTINCT FROM i.payable_currency OR p_paid_at IS NULL OR p_paid_at<i.created_at OR p_paid_at>clock_timestamp() THEN RAISE EXCEPTION 'Payment evidence mismatch' USING errcode='22023';END IF;
 SELECT * INTO r FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=p_invoice;
 IF FOUND THEN
  IF (r.merchant_reference,r.provider_payment_id,r.provider_checkout_id,r.paid_minor,r.currency,r.paid_at) IS DISTINCT FROM (p_merchant_ref,p_payment_id,p_checkout_id,p_paid_minor,p_currency,p_paid_at) THEN RAISE EXCEPTION 'Payment receipt conflict' USING errcode='40001';END IF;
  IF p_event_id IS NOT NULL THEN
   INSERT INTO tw_billing_private.organization_payment_event_reference_v1(invoice_id,merchant_reference,event_id)
   VALUES(p_invoice,p_merchant_ref,p_event_id) ON CONFLICT(invoice_id) DO NOTHING;
   IF NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_payment_event_reference_v1 WHERE invoice_id=p_invoice AND merchant_reference=p_merchant_ref AND event_id=p_event_id) THEN RAISE EXCEPTION 'Payment event conflict' USING errcode='40001';END IF;
  END IF;
  RETURN p_invoice;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding c WHERE c.invoice_id=p_invoice AND c.merchant_reference=p_merchant_ref AND c.checkout_id=p_checkout_id) THEN RAISE EXCEPTION 'Unbound checkout' USING errcode='42501';END IF;
 -- Current-term fulfillment only. Future/expired terms need explicit
 -- reconciliation; a late event cannot overwrite a newer entitlement.
 IF i.period_start>clock_timestamp() OR i.period_end<=clock_timestamp() THEN RAISE EXCEPTION 'Payment term needs reconciliation' USING errcode='40001';END IF;
 SELECT old.period_end INTO prior_end FROM tw_billing_private.organization_entitlement e JOIN tw_billing_private.organization_invoices old ON old.invoice_id=e.invoice_id WHERE e.org_id=i.org_id;
 IF prior_end IS NOT NULL AND prior_end>i.period_start THEN RAISE EXCEPTION 'Entitlement term conflict' USING errcode='40001';END IF;
 INSERT INTO tw_billing_private.organization_payment_receipts(invoice_id,provider,merchant_reference,provider_payment_id,provider_checkout_id,provider_event_id,paid_minor,currency,paid_at,evidence_source)
 VALUES(p_invoice,'paymongo',p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at,CASE WHEN p_event_id IS NULL THEN 'provider-readback' ELSE 'event-reference' END);
 IF p_event_id IS NOT NULL THEN
  INSERT INTO tw_billing_private.organization_payment_event_reference_v1(invoice_id,merchant_reference,event_id) VALUES(p_invoice,p_merchant_ref,p_event_id);
 END IF;
 INSERT INTO tw_billing_private.organization_entitlement(org_id,invoice_id) VALUES(i.org_id,p_invoice)
 ON CONFLICT(org_id) DO UPDATE SET invoice_id=excluded.invoice_id;
 -- Set the exact purchased amount, never add it repeatedly. Do not enable
 -- hard enforcement, file capacity, billing status or deletion here.
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=i.additional_database_gb WHERE org_id=i.org_id;
 RETURN p_invoice;
END $function$
;

REVOKE ALL ON FUNCTION tw_billing_private.apply_confirmed_payment_v4(uuid,text,text,text,text,bigint,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- The existing administrative event-reference path must not accept null.
CREATE OR REPLACE FUNCTION tw_billing_private.post_confirmed_organization_payment(p_invoice uuid,p_merchant_ref text,p_payment_id text,p_checkout_id text,p_event_id text,p_paid_minor bigint,p_currency text,p_paid_at timestamptz)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $admin$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR p_event_id IS NULL THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 RETURN tw_billing_private.apply_confirmed_payment_v4(p_invoice,p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at);
END $admin$;
REVOKE ALL ON FUNCTION tw_billing_private.post_confirmed_organization_payment(uuid,text,text,text,text,bigint,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Trusted admin only. Browser cannot select provider IDs or amounts.
CREATE FUNCTION tw_billing_private.read_reconciliation_target_v1(p_invoice uuid,p_payer uuid,p_merchant_ref text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $target$
DECLARE i tw_billing_private.organization_invoices%rowtype;c tw_billing_private.organization_checkout_binding%rowtype;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=i.org_id AND o.owner_id=p_payer AND o.status='active' AND m.status='active' FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payer unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF i.payer_id IS DISTINCT FROM p_payer OR i.merchant_reference IS DISTINCT FROM p_merchant_ref THEN RAISE EXCEPTION 'Invoice unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT c FROM tw_billing_private.organization_checkout_binding WHERE invoice_id=p_invoice AND merchant_reference=p_merchant_ref;
 RETURN jsonb_build_object('invoiceId',i.invoice_id,'merchantReference',i.merchant_reference,'checkoutId',c.checkout_id,'payableMinor',i.payable_minor,'currency',i.payable_currency,'createdAt',ceil(extract(epoch FROM i.created_at)*1000)::bigint);
END $target$;

-- Separate private provenance. No synthetic event ID. Recheck payer and
-- immutable bound checkout under the organization lock before settlement.
CREATE FUNCTION tw_billing_private.post_reconciled_payment_v1(p_invoice uuid,p_payer uuid,p_merchant_ref text,p_payment_id text,p_checkout_id text,p_paid_minor bigint,p_currency text,p_paid_at timestamptz)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $readback$
DECLARE target jsonb;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 target:=tw_billing_private.read_reconciliation_target_v1(p_invoice,p_payer,p_merchant_ref);
 IF target->>'checkoutId' IS DISTINCT FROM p_checkout_id THEN RAISE EXCEPTION 'Checkout mismatch' USING errcode='42501';END IF;
 RETURN tw_billing_private.apply_confirmed_payment_v4(p_invoice,p_merchant_ref,p_payment_id,p_checkout_id,NULL,p_paid_minor,p_currency,p_paid_at);
END $readback$;
REVOKE ALL ON FUNCTION tw_billing_private.read_reconciliation_target_v1(uuid,uuid,text),tw_billing_private.post_reconciled_payment_v1(uuid,uuid,text,text,text,bigint,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
COMMIT;
