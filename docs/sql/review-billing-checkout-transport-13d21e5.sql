-- 13D21E.5 REVIEW ONLY. Requires reviewed E.1-E.4 schema.
-- No key, grant, provider operation or deployment.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
-- Associate the user-created immutable claim with its original actor/session.
-- Administrator-created claims without this association remain admin-only.
CREATE TABLE tw_billing_private.checkout_claim_actor_v1(
 invoice_id uuid PRIMARY KEY REFERENCES tw_billing_private.organization_checkout_creation_v1(invoice_id),
 payer_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 session_id uuid NOT NULL
);
CREATE TABLE tw_billing_private.checkout_admission_v1(
 payer_id uuid PRIMARY KEY REFERENCES tw_identity.principals(id),
 opened_at timestamptz NOT NULL
);
ALTER TABLE tw_billing_private.checkout_claim_actor_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_billing_private.checkout_admission_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_private.checkout_claim_actor_v1,tw_billing_private.checkout_admission_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TRIGGER checkout_claim_actor_immutable BEFORE UPDATE OR DELETE ON tw_billing_private.checkout_claim_actor_v1 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
CREATE TRIGGER checkout_claim_actor_no_truncate BEFORE TRUNCATE ON tw_billing_private.checkout_claim_actor_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();

CREATE FUNCTION tw_billing_private.checkout_eligible_invoice_v1(p_invoice uuid,p_payer uuid,p_merchant text)
RETURNS tw_billing_private.organization_invoices LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $eligible$
DECLARE i tw_billing_private.organization_invoices%rowtype;
BEGIN
 i:=tw_billing_private.billing_payer_invoice_v1(p_invoice,p_payer);
 IF i.merchant_reference IS DISTINCT FROM p_merchant OR i.period_start>clock_timestamp() OR i.period_end<=clock_timestamp()
 OR EXISTS(SELECT 1 FROM tw_billing_private.organization_payment_receipts r WHERE r.invoice_id=i.invoice_id)
 THEN RAISE EXCEPTION 'Checkout unavailable' USING errcode='42501';END IF;
 RETURN i;
END $eligible$;

-- Shared cooldown for provider create/retrieve starts; no provider work until
-- the RPC transaction commits. Not a provider quota or replacement policy.
CREATE FUNCTION tw_billing_private.checkout_admit_v1(p_payer uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $admit$
BEGIN
 IF current_user<>'postgres' OR session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR p_payer IS DISTINCT FROM tw_identity.actor() THEN RAISE EXCEPTION 'Checkout admission denied' USING errcode='42501';END IF;
 INSERT INTO tw_billing_private.checkout_admission_v1 AS old(payer_id,opened_at) VALUES(p_payer,clock_timestamp())
 ON CONFLICT(payer_id) DO UPDATE SET opened_at=clock_timestamp() WHERE old.opened_at<=clock_timestamp()-interval '60 seconds';
 IF NOT FOUND THEN RAISE EXCEPTION 'Checkout throttled' USING errcode='42501';END IF;
END $admit$;
REVOKE ALL ON FUNCTION tw_billing_private.checkout_eligible_invoice_v1(uuid,uuid,text),tw_billing_private.checkout_admit_v1(uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

CREATE FUNCTION public.tw_billing_checkout_claim_v1(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $claim$
DECLARE e jsonb;v jsonb;i tw_billing_private.organization_invoices%rowtype;c uuid;
BEGIN
 e:=tw_billing_private.authorize_billing_call_v1('checkout-claim',p_envelope,p_signature);v:=e->'payload';
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(v) x) IS DISTINCT FROM 'invoiceId,merchantReference' THEN RAISE EXCEPTION 'Checkout scope denied' USING errcode='42501';END IF;
 i:=tw_billing_private.checkout_eligible_invoice_v1((v->>'invoiceId')::uuid,(e->>'actorId')::uuid,v->>'merchantReference');
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding b WHERE b.invoice_id=i.invoice_id) THEN RAISE EXCEPTION 'Checkout unavailable' USING errcode='42501';END IF;
 PERFORM tw_billing_private.checkout_admit_v1(i.payer_id);
 INSERT INTO tw_billing_private.organization_checkout_creation_v1(invoice_id) VALUES(i.invoice_id) ON CONFLICT(invoice_id) DO NOTHING RETURNING claim_id INTO c;
 IF c IS NULL THEN RAISE EXCEPTION 'Checkout requires reconciliation' USING errcode='40001';END IF;
 INSERT INTO tw_billing_private.checkout_claim_actor_v1(invoice_id,payer_id,session_id) VALUES(i.invoice_id,i.payer_id,(e->>'sessionId')::uuid);
 RETURN jsonb_build_object('invoiceId',i.invoice_id,'claimId',c,'merchantReference',i.merchant_reference,'payableMinor',i.payable_minor,'currency',i.payable_currency);
END $claim$;

-- Record-only: no URL, no binding, no entitlement. Permit the original
-- still-authenticated claim session to preserve the known provider ID even
-- if organization ownership/term changed. Revoked session cannot write;
-- administrator-only observation recovery remains separate.
CREATE FUNCTION public.tw_billing_checkout_observe_v1(p_envelope text,p_signature text)
RETURNS text LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $observe$
DECLARE e jsonb;v jsonb;i tw_billing_private.organization_invoices%rowtype;seen tw_billing_private.organization_checkout_observation_v1%rowtype;
BEGIN
 e:=tw_billing_private.authorize_billing_call_v1('checkout-observe',p_envelope,p_signature);v:=e->'payload';
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(v) x) IS DISTINCT FROM 'checkoutId,claimId,invoiceId,merchantReference'
 OR coalesce(v->>'checkoutId','')!~'^cs_[A-Za-z0-9_-]{1,150}$' THEN RAISE EXCEPTION 'Checkout observation denied' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=(v->>'invoiceId')::uuid FOR UPDATE;
 IF i.merchant_reference IS DISTINCT FROM v->>'merchantReference' OR i.payer_id IS DISTINCT FROM (e->>'actorId')::uuid
 OR NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_creation_v1 c JOIN tw_billing_private.checkout_claim_actor_v1 a USING(invoice_id)
 WHERE c.invoice_id=i.invoice_id AND c.claim_id=(v->>'claimId')::uuid AND a.payer_id=i.payer_id AND a.session_id=(e->>'sessionId')::uuid)
 OR EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding b WHERE b.invoice_id=i.invoice_id AND (b.merchant_reference,b.checkout_id) IS DISTINCT FROM (i.merchant_reference,v->>'checkoutId'))
 THEN RAISE EXCEPTION 'Checkout observation denied' USING errcode='42501';END IF;
 INSERT INTO tw_billing_private.organization_checkout_observation_v1(invoice_id,merchant_reference,checkout_id)
 VALUES(i.invoice_id,i.merchant_reference,v->>'checkoutId') ON CONFLICT(invoice_id) DO NOTHING;
 SELECT * INTO STRICT seen FROM tw_billing_private.organization_checkout_observation_v1 WHERE invoice_id=i.invoice_id;
 IF (seen.merchant_reference,seen.checkout_id) IS DISTINCT FROM (i.merchant_reference,v->>'checkoutId') THEN RAISE EXCEPTION 'Checkout observation conflict' USING errcode='40001';END IF;
 RETURN seen.checkout_id;
END $observe$;

CREATE FUNCTION public.tw_billing_checkout_resume_v1(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $resume$
DECLARE e jsonb;v jsonb;i tw_billing_private.organization_invoices%rowtype;c uuid;s tw_billing_private.organization_checkout_observation_v1%rowtype;
BEGIN
 e:=tw_billing_private.authorize_billing_call_v1('checkout-resume',p_envelope,p_signature);v:=e->'payload';
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(v) x) IS DISTINCT FROM 'invoiceId,merchantReference' THEN RAISE EXCEPTION 'Checkout scope denied' USING errcode='42501';END IF;
 i:=tw_billing_private.checkout_eligible_invoice_v1((v->>'invoiceId')::uuid,(e->>'actorId')::uuid,v->>'merchantReference');
 SELECT claim_id INTO STRICT c FROM tw_billing_private.organization_checkout_creation_v1 WHERE invoice_id=i.invoice_id;
 SELECT * INTO STRICT s FROM tw_billing_private.organization_checkout_observation_v1 WHERE invoice_id=i.invoice_id AND merchant_reference=i.merchant_reference;
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.checkout_claim_actor_v1 a WHERE a.invoice_id=i.invoice_id AND a.payer_id=i.payer_id)
 OR EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding b WHERE b.invoice_id=i.invoice_id AND (b.merchant_reference,b.checkout_id) IS DISTINCT FROM (i.merchant_reference,s.checkout_id))
 THEN RAISE EXCEPTION 'Checkout resume denied' USING errcode='42501';END IF;
 PERFORM tw_billing_private.checkout_admit_v1(i.payer_id);
 RETURN jsonb_build_object('invoiceId',i.invoice_id,'claimId',c,'merchantReference',i.merchant_reference,'payableMinor',i.payable_minor,'currency',i.payable_currency,'checkoutId',s.checkout_id);
END $resume$;

CREATE FUNCTION public.tw_billing_checkout_finish_v1(p_envelope text,p_signature text)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $finish$
DECLARE e jsonb;v jsonb;i tw_billing_private.organization_invoices%rowtype;b tw_billing_private.organization_checkout_binding%rowtype;
BEGIN
 e:=tw_billing_private.authorize_billing_call_v1('checkout-finish',p_envelope,p_signature);v:=e->'payload';
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(v) x) IS DISTINCT FROM 'checkoutId,claimId,invoiceId,merchantReference'
 OR coalesce(v->>'checkoutId','')!~'^cs_[A-Za-z0-9_-]{1,150}$' THEN RAISE EXCEPTION 'Checkout scope denied' USING errcode='42501';END IF;
 i:=tw_billing_private.checkout_eligible_invoice_v1((v->>'invoiceId')::uuid,(e->>'actorId')::uuid,v->>'merchantReference');
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_creation_v1 c JOIN tw_billing_private.checkout_claim_actor_v1 a USING(invoice_id)
 JOIN tw_billing_private.organization_checkout_observation_v1 s USING(invoice_id)
 WHERE c.invoice_id=i.invoice_id AND c.claim_id=(v->>'claimId')::uuid AND a.payer_id=i.payer_id AND s.merchant_reference=i.merchant_reference AND s.checkout_id=v->>'checkoutId')
 THEN RAISE EXCEPTION 'Checkout binding denied' USING errcode='42501';END IF;
 -- Same private immutable binding table/constraints as the administrator
 -- path. No widening of the existing administrator-only function.
 INSERT INTO tw_billing_private.organization_checkout_binding(invoice_id,merchant_reference,checkout_id,checkout_reference)
 VALUES(i.invoice_id,i.merchant_reference,v->>'checkoutId','tw-'||i.invoice_id::text) ON CONFLICT(invoice_id) DO NOTHING;
 SELECT * INTO STRICT b FROM tw_billing_private.organization_checkout_binding WHERE invoice_id=i.invoice_id;
 IF (b.merchant_reference,b.checkout_id,b.checkout_reference) IS DISTINCT FROM (i.merchant_reference,v->>'checkoutId','tw-'||i.invoice_id::text) THEN RAISE EXCEPTION 'Checkout binding conflict' USING errcode='40001';END IF;
 RETURN i.invoice_id;
END $finish$;
REVOKE ALL ON FUNCTION public.tw_billing_checkout_claim_v1(text,text),public.tw_billing_checkout_observe_v1(text,text),public.tw_billing_checkout_resume_v1(text,text),public.tw_billing_checkout_finish_v1(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
COMMIT;
