-- 13D21E REVIEW CANDIDATE ONLY: do not apply or grant at this checkpoint.
-- The private administrator owns reservation and binding. No route, provider
-- credential, invoice or checkout is created by installing this schema.
BEGIN;
CREATE TABLE tw_billing_private.organization_checkout_creation_v1(
 invoice_id uuid PRIMARY KEY REFERENCES tw_billing_private.organization_invoices(invoice_id),
 claim_id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 claimed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE tw_billing_private.organization_checkout_creation_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_private.organization_checkout_creation_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TRIGGER checkout_creation_immutable BEFORE UPDATE OR DELETE ON tw_billing_private.organization_checkout_creation_v1 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
CREATE TRIGGER checkout_creation_no_truncate BEFORE TRUNCATE ON tw_billing_private.organization_checkout_creation_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();

-- Commit before contacting provider. Never return a prior claim on retry.
CREATE FUNCTION tw_billing_private.claim_checkout_creation_v1(p_invoice uuid,p_payer uuid,p_merchant_ref text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $claim$
DECLARE i tw_billing_private.organization_invoices%rowtype;c uuid;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=i.org_id AND o.owner_id=p_payer AND o.status='active' AND m.status='active' FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payer unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF i.payer_id IS DISTINCT FROM p_payer OR i.merchant_reference IS DISTINCT FROM p_merchant_ref OR i.period_start>clock_timestamp() OR i.period_end<=clock_timestamp()
 OR EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding WHERE invoice_id=p_invoice)
 OR EXISTS(SELECT 1 FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=p_invoice)
 THEN RAISE EXCEPTION 'Checkout unavailable' USING errcode='42501';END IF;
 INSERT INTO tw_billing_private.organization_checkout_creation_v1(invoice_id) VALUES(p_invoice)
 ON CONFLICT(invoice_id) DO NOTHING RETURNING claim_id INTO c;
 IF c IS NULL THEN RAISE EXCEPTION 'Checkout requires reconciliation' USING errcode='40001';END IF;
 RETURN jsonb_build_object('invoiceId',i.invoice_id,'claimId',c,'merchantReference',i.merchant_reference,'payableMinor',i.payable_minor,'currency',i.payable_currency);
END $claim$;

-- E.1: record the provider identity independently of full verification.
-- Immutable, private and unique within the configured merchant namespace.
CREATE TABLE tw_billing_private.organization_checkout_observation_v1(
 invoice_id uuid PRIMARY KEY REFERENCES tw_billing_private.organization_checkout_creation_v1(invoice_id),
 merchant_reference text NOT NULL,
 checkout_id text NOT NULL CHECK(checkout_id~'^cs_[A-Za-z0-9_-]{1,150}$'),
 observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(merchant_reference,checkout_id)
);
ALTER TABLE tw_billing_private.organization_checkout_observation_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_private.organization_checkout_observation_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TRIGGER checkout_observation_immutable BEFORE UPDATE OR DELETE ON tw_billing_private.organization_checkout_observation_v1 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
CREATE TRIGGER checkout_observation_no_truncate BEFORE TRUNCATE ON tw_billing_private.organization_checkout_observation_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();

-- Preserve the provider identity even if payer access or invoice term changed
-- during creation. This is not authorization to deliver a checkout URL.
CREATE FUNCTION tw_billing_private.record_checkout_observation_v1(p_invoice uuid,p_claim uuid,p_merchant_ref text,p_checkout_id text)
RETURNS text LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $observe$
DECLARE i tw_billing_private.organization_invoices%rowtype;v tw_billing_private.organization_checkout_observation_v1%rowtype;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF i.merchant_reference IS DISTINCT FROM p_merchant_ref OR NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_creation_v1 WHERE invoice_id=p_invoice AND claim_id=p_claim)
 OR p_checkout_id IS NULL OR p_checkout_id!~'^cs_[A-Za-z0-9_-]{1,150}$' THEN RAISE EXCEPTION 'Checkout observation denied' USING errcode='42501';END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding WHERE invoice_id=p_invoice AND (merchant_reference,checkout_id) IS DISTINCT FROM (p_merchant_ref,p_checkout_id)) THEN RAISE EXCEPTION 'Checkout observation conflict' USING errcode='40001';END IF;
 INSERT INTO tw_billing_private.organization_checkout_observation_v1(invoice_id,merchant_reference,checkout_id)
 VALUES(p_invoice,p_merchant_ref,p_checkout_id) ON CONFLICT(invoice_id) DO NOTHING;
 SELECT * INTO STRICT v FROM tw_billing_private.organization_checkout_observation_v1 WHERE invoice_id=p_invoice;
 IF (v.merchant_reference,v.checkout_id) IS DISTINCT FROM (p_merchant_ref,p_checkout_id) THEN RAISE EXCEPTION 'Checkout observation conflict' USING errcode='40001';END IF;
 RETURN v.checkout_id;
END $observe$;

-- E.2: retrieve the recorded identity for an eligible payer only. No new claim.
CREATE FUNCTION tw_billing_private.resume_checkout_creation_v1(p_invoice uuid,p_payer uuid,p_merchant_ref text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $resume$
DECLARE i tw_billing_private.organization_invoices%rowtype;c uuid;v tw_billing_private.organization_checkout_observation_v1%rowtype;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=i.org_id AND o.owner_id=p_payer AND o.status='active' AND m.status='active' FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payer unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF i.payer_id IS DISTINCT FROM p_payer OR i.merchant_reference IS DISTINCT FROM p_merchant_ref OR i.period_start>clock_timestamp() OR i.period_end<=clock_timestamp()
 OR EXISTS(SELECT 1 FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=p_invoice)
 THEN RAISE EXCEPTION 'Checkout unavailable' USING errcode='42501';END IF;
 SELECT claim_id INTO STRICT c FROM tw_billing_private.organization_checkout_creation_v1 WHERE invoice_id=p_invoice;
 SELECT * INTO STRICT v FROM tw_billing_private.organization_checkout_observation_v1 WHERE invoice_id=p_invoice AND merchant_reference=p_merchant_ref;
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding WHERE invoice_id=p_invoice AND (merchant_reference,checkout_id) IS DISTINCT FROM (p_merchant_ref,v.checkout_id)) THEN RAISE EXCEPTION 'Checkout observation conflict' USING errcode='40001';END IF;
 RETURN jsonb_build_object('invoiceId',i.invoice_id,'claimId',c,'merchantReference',i.merchant_reference,'payableMinor',i.payable_minor,'currency',i.payable_currency,'checkoutId',v.checkout_id);
END $resume$;
REVOKE ALL ON FUNCTION tw_billing_private.record_checkout_observation_v1(uuid,uuid,text,text),tw_billing_private.resume_checkout_creation_v1(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Binding is committed before URL release. Recheck payer and term. An exact
-- repeated binding is idempotent while still eligible; never repeat creation.
CREATE FUNCTION tw_billing_private.finish_checkout_creation_v1(p_invoice uuid,p_claim uuid,p_payer uuid,p_merchant_ref text,p_checkout_id text)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $finish$
DECLARE i tw_billing_private.organization_invoices%rowtype;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=i.org_id AND o.owner_id=p_payer AND o.status='active' AND m.status='active' FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payer unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF i.payer_id IS DISTINCT FROM p_payer OR i.merchant_reference IS DISTINCT FROM p_merchant_ref OR i.period_start>clock_timestamp() OR i.period_end<=clock_timestamp()
 OR EXISTS(SELECT 1 FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=p_invoice)
 THEN RAISE EXCEPTION 'Checkout unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_billing_private.organization_checkout_creation_v1 WHERE invoice_id=p_invoice AND claim_id=p_claim;
 IF NOT FOUND THEN RAISE EXCEPTION 'Checkout claim unavailable' USING errcode='42501';END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_observation_v1 WHERE invoice_id=p_invoice AND merchant_reference=p_merchant_ref AND checkout_id=p_checkout_id) THEN RAISE EXCEPTION 'Checkout observation unavailable' USING errcode='42501';END IF;
 RETURN tw_billing_private.bind_approved_checkout(p_invoice,p_merchant_ref,p_checkout_id);
END $finish$;
REVOKE ALL ON FUNCTION tw_billing_private.claim_checkout_creation_v1(uuid,uuid,text),tw_billing_private.finish_checkout_creation_v1(uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
COMMIT;
