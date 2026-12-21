-- 13D21E.4 REVIEW ONLY. No key provisioning, grants, or activation.
-- Requires E.1–E.3 installed after review. Separate billing proof domain.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
CREATE TABLE tw_billing_private.billing_proof_key(
 singleton boolean PRIMARY KEY CHECK(singleton),
 key_material bytea NOT NULL CHECK(octet_length(key_material)=32 AND key_material<>decode(repeat('00',32),'hex'))
);
CREATE TABLE tw_billing_private.billing_proof_nonce(nonce uuid PRIMARY KEY,expires_at bigint NOT NULL CHECK(expires_at>0));
CREATE INDEX billing_proof_nonce_expiry ON tw_billing_private.billing_proof_nonce(expires_at,nonce);
CREATE TABLE tw_billing_private.reconciliation_admission_v1(
 payer_id uuid PRIMARY KEY REFERENCES tw_identity.principals(id),
 invoice_id uuid NOT NULL REFERENCES tw_billing_private.organization_invoices(invoice_id),
 session_id uuid NOT NULL, attempt_id uuid NOT NULL UNIQUE,
 opened_at timestamptz NOT NULL, consumed boolean NOT NULL DEFAULT false
);
ALTER TABLE tw_billing_private.billing_proof_key ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_billing_private.billing_proof_nonce ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_billing_private.reconciliation_admission_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_private.billing_proof_key,tw_billing_private.billing_proof_nonce,tw_billing_private.reconciliation_admission_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE FUNCTION tw_billing_private.authorize_billing_call_v1(p_expected_operation text,p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $proof$
DECLARE
 key_bytes bytea; expected_mac bytea; supplied_mac bytea; delta integer:=0; i integer;
 e jsonb; actor_id uuid; session_id text; proof_nonce uuid; expires bigint; ts bigint;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'iss' IS DISTINCT FROM 'https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
 OR auth.jwt()->'aud' IS DISTINCT FROM '"authenticated"'::jsonb
 OR auth.jwt()->'is_anonymous' IS DISTINCT FROM 'false'::jsonb
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['status','reconcile-open','reconcile-settle','checkout-claim','checkout-observe','checkout-resume','checkout-finish'])
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND 4096
 OR p_signature IS NULL OR p_signature!~'^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'Billing authorization denied' USING errcode='42501';END IF;
 actor_id:=tw_identity.actor();
 session_id:=auth.jwt()->>'session_id';
 IF session_id IS NULL OR session_id!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.principals p WHERE p.id=actor_id AND p.state='active')
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry r WHERE r.subject=actor_id)
 OR NOT EXISTS(SELECT 1 FROM auth.sessions s WHERE s.id::text=session_id AND s.user_id=auth.uid())
 THEN RAISE EXCEPTION 'Billing authorization denied' USING errcode='42501';END IF;
 SELECT k.key_material INTO key_bytes FROM tw_billing_private.billing_proof_key k WHERE singleton;
 IF key_bytes IS NULL THEN RAISE EXCEPTION 'Billing authorization unavailable' USING errcode='42501';END IF;
 expected_mac:=extensions.hmac(convert_to('talaworks-billing-proof-v1'||chr(10)||p_envelope,'UTF8'),key_bytes,'sha256');
 supplied_mac:=decode(p_signature,'hex');
 FOR i IN 0..31 LOOP
  delta:=delta | (get_byte(expected_mac,i) # get_byte(supplied_mac,i));
 END LOOP;
 IF delta<>0 THEN RAISE EXCEPTION 'Billing authorization denied' USING errcode='42501';END IF;
 e:=p_envelope::jsonb;
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Billing authorization denied' USING errcode='42501';END IF;
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e) k) IS DISTINCT FROM 'actorId,expiresAt,nonce,operation,payload,sessionId,version'
 OR e->'version' IS DISTINCT FROM '1'::jsonb
 OR e->'actorId' IS DISTINCT FROM to_jsonb(actor_id::text)
 OR e->'sessionId' IS DISTINCT FROM to_jsonb(session_id)
 OR e->'operation' IS DISTINCT FROM to_jsonb(p_expected_operation)
 OR jsonb_typeof(e->'payload') IS DISTINCT FROM 'object'
 OR (e->'payload') ?| ARRAY['p_actor','p_session']
 OR jsonb_typeof(e->'nonce') IS DISTINCT FROM 'string'
 OR e->>'nonce'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR jsonb_typeof(e->'expiresAt') IS DISTINCT FROM 'number'
 OR e->>'expiresAt'!~'^[1-9][0-9]{0,11}$'
 THEN RAISE EXCEPTION 'Billing authorization denied' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 expires:=(e->>'expiresAt')::bigint; proof_nonce:=(e->>'nonce')::uuid;
 IF expires<=ts OR expires>ts+60 THEN RAISE EXCEPTION 'Billing authorization expired' USING errcode='42501';END IF;
 -- Bounded removal of expired proof nonces only; no billing release.
 DELETE FROM tw_billing_private.billing_proof_nonce n
 WHERE n.nonce IN (SELECT x.nonce FROM tw_billing_private.billing_proof_nonce x
 WHERE x.expires_at<=ts ORDER BY x.expires_at,x.nonce LIMIT 64 FOR UPDATE SKIP LOCKED);
 INSERT INTO tw_billing_private.billing_proof_nonce(nonce,expires_at) VALUES(proof_nonce,expires) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing authorization replay denied' USING errcode='42501';END IF;
 RETURN e;
END $proof$;

REVOKE ALL ON FUNCTION tw_billing_private.authorize_billing_call_v1(text,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Internal scope helper. Only fixed, proof-verified wrappers call it.
CREATE FUNCTION tw_billing_private.billing_payer_invoice_v1(p_invoice uuid,p_payer uuid)
RETURNS tw_billing_private.organization_invoices LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $scope$
DECLARE i tw_billing_private.organization_invoices%rowtype;
BEGIN
 IF current_user<>'postgres' OR session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated' OR p_payer IS DISTINCT FROM tw_identity.actor() THEN RAISE EXCEPTION 'Billing scope denied' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id JOIN tw_identity.principals p ON p.id=o.owner_id WHERE o.id=i.org_id AND o.owner_id=p_payer AND o.status='active' AND m.status='active' AND p.state='active' FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing scope denied' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF i.payer_id IS DISTINCT FROM p_payer THEN RAISE EXCEPTION 'Billing scope denied' USING errcode='42501';END IF;
 RETURN i;
END $scope$;
REVOKE ALL ON FUNCTION tw_billing_private.billing_payer_invoice_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

CREATE FUNCTION public.tw_billing_status_v1(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $status$
DECLARE e jsonb;i tw_billing_private.organization_invoices%rowtype;s text;
BEGIN
 e:=tw_billing_private.authorize_billing_call_v1('status',p_envelope,p_signature);
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(e->'payload') x) IS DISTINCT FROM 'invoiceId' THEN RAISE EXCEPTION 'Billing scope denied' USING errcode='42501';END IF;
 i:=tw_billing_private.billing_payer_invoice_v1((e->'payload'->>'invoiceId')::uuid,(e->>'actorId')::uuid);
 s:=CASE WHEN EXISTS(SELECT 1 FROM tw_billing_private.organization_payment_receipts r WHERE r.invoice_id=i.invoice_id) THEN 'fulfilled'
 WHEN EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding b WHERE b.invoice_id=i.invoice_id) THEN 'payment-unconfirmed'
 WHEN EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_creation_v1 c WHERE c.invoice_id=i.invoice_id) THEN 'checkout-review-required'
 ELSE 'invoice-issued' END;
 RETURN jsonb_build_object('invoiceId',i.invoice_id,'payableMinor',i.payable_minor,'currency',i.payable_currency,'status',s);
END $status$;

-- One admission per payer across all their invoices/sessions every 60s.
-- This row is bounded per principal; no provider GET before commit.
CREATE FUNCTION public.tw_billing_reconcile_open_v1(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $open$
DECLARE e jsonb;i tw_billing_private.organization_invoices%rowtype;c tw_billing_private.organization_checkout_binding%rowtype;a uuid:=gen_random_uuid();
BEGIN
 e:=tw_billing_private.authorize_billing_call_v1('reconcile-open',p_envelope,p_signature);
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(e->'payload') x) IS DISTINCT FROM 'invoiceId,merchantReference' THEN RAISE EXCEPTION 'Billing scope denied' USING errcode='42501';END IF;
 i:=tw_billing_private.billing_payer_invoice_v1((e->'payload'->>'invoiceId')::uuid,(e->>'actorId')::uuid);
 IF i.merchant_reference IS DISTINCT FROM e->'payload'->>'merchantReference' OR EXISTS(SELECT 1 FROM tw_billing_private.organization_payment_receipts r WHERE r.invoice_id=i.invoice_id) THEN RAISE EXCEPTION 'Reconciliation unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT c FROM tw_billing_private.organization_checkout_binding WHERE invoice_id=i.invoice_id AND merchant_reference=i.merchant_reference;
 INSERT INTO tw_billing_private.reconciliation_admission_v1 AS old(payer_id,invoice_id,session_id,attempt_id,opened_at,consumed)
 VALUES(i.payer_id,i.invoice_id,(e->>'sessionId')::uuid,a,clock_timestamp(),false)
 ON CONFLICT(payer_id) DO UPDATE SET invoice_id=excluded.invoice_id,session_id=excluded.session_id,attempt_id=excluded.attempt_id,opened_at=clock_timestamp(),consumed=false
 WHERE old.opened_at<=clock_timestamp()-interval '60 seconds';
 IF NOT FOUND THEN RAISE EXCEPTION 'Reconciliation throttled' USING errcode='42501';END IF;
 RETURN jsonb_build_object('invoiceId',i.invoice_id,'merchantReference',i.merchant_reference,'checkoutId',c.checkout_id,'payableMinor',i.payable_minor,'currency',i.payable_currency,'createdAt',ceil(extract(epoch FROM i.created_at)*1000)::bigint,'attemptId',a);
END $open$;

CREATE FUNCTION public.tw_billing_reconcile_settle_v1(p_envelope text,p_signature text)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $settle$
DECLARE e jsonb;v jsonb;i tw_billing_private.organization_invoices%rowtype;
BEGIN
 e:=tw_billing_private.authorize_billing_call_v1('reconcile-settle',p_envelope,p_signature);v:=e->'payload';
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(v) x) IS DISTINCT FROM 'attemptId,checkoutId,currency,invoiceId,merchantReference,paidAt,paidMinor,paymentId,source'
 OR v->>'source' IS DISTINCT FROM 'provider-readback' OR v->>'currency' IS DISTINCT FROM 'PHP'
 OR jsonb_typeof(v->'paidMinor') IS DISTINCT FROM 'number' OR coalesce(v->>'paidMinor','')!~'^[1-9][0-9]{0,15}$'
 OR coalesce(v->>'paidAt','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.]000Z$'
 THEN RAISE EXCEPTION 'Reconciliation evidence denied' USING errcode='42501';END IF;
 i:=tw_billing_private.billing_payer_invoice_v1((v->>'invoiceId')::uuid,(e->>'actorId')::uuid);
 IF i.merchant_reference IS DISTINCT FROM v->>'merchantReference' OR (v->>'paidMinor')::bigint>9007199254740991
 OR NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding b WHERE b.invoice_id=i.invoice_id AND b.merchant_reference=i.merchant_reference AND b.checkout_id=v->>'checkoutId') THEN RAISE EXCEPTION 'Reconciliation evidence denied' USING errcode='42501';END IF;
 UPDATE tw_billing_private.reconciliation_admission_v1 SET consumed=true
 WHERE payer_id=i.payer_id AND invoice_id=i.invoice_id AND session_id=(e->>'sessionId')::uuid AND attempt_id=(v->>'attemptId')::uuid AND NOT consumed AND opened_at>clock_timestamp()-interval '60 seconds';
 IF NOT FOUND THEN RAISE EXCEPTION 'Reconciliation admission denied' USING errcode='42501';END IF;
 RETURN tw_billing_private.apply_confirmed_payment_v4(i.invoice_id,i.merchant_reference,v->>'paymentId',v->>'checkoutId',NULL,(v->>'paidMinor')::bigint,'PHP',(v->>'paidAt')::timestamptz);
END $settle$;
REVOKE ALL ON FUNCTION public.tw_billing_status_v1(text,text),public.tw_billing_reconcile_open_v1(text,text),public.tw_billing_reconcile_settle_v1(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
COMMIT;
