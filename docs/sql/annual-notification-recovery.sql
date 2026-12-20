-- Apply after annual-expiry-review.sql. Only the restricted monitor can
-- query one exact reference or queue a dual-signed recovery. No new login,
-- checkout creation, receipt write or access grant is exposed.
BEGIN;
SET LOCAL lock_timeout='3s';
CREATE FUNCTION tw_annual_monitoring.notification_target_v1(p_invoice uuid,p_checkout text,p_payment text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $target$
DECLARE c tw_billing_private.annual_checkout_claims_v1%rowtype;
 a tw_billing_private.annual_unpaid_archive_v1%rowtype;
 result text;
BEGIN
 IF session_user<>'tw_annual_monitor' OR current_user<>'postgres' OR p_invoice IS NULL
   OR (p_checkout ~ '^cs_[A-Za-z0-9_-]{1,150}$') IS NOT TRUE
   OR (p_payment ~ '^pay_[A-Za-z0-9_-]{1,128}$') IS NOT TRUE
 THEN RAISE EXCEPTION 'Restricted recovery' USING errcode='42501'; END IF;
 SELECT * INTO c FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=p_invoice
   AND merchant='talaworks-annual-v1';
 IF FOUND THEN
  IF c.checkout_id IS NOT NULL AND c.checkout_id<>p_checkout THEN RETURN NULL; END IF;
  IF c.settled THEN
   IF EXISTS(SELECT FROM tw_billing_private.organization_payment_receipts
    WHERE invoice_id=p_invoice AND provider_payment_id=p_payment AND provider_checkout_id=p_checkout
     AND merchant_reference=c.merchant AND currency='PHP' AND paid_minor=c.amount)
   THEN RETURN jsonb_build_object('state','settled'); END IF;
   RETURN NULL;
  END IF;
  IF NOT EXISTS(SELECT FROM tw_identity.organizations o JOIN tw_identity.memberships m
      ON o.id=m.org_id AND m.principal_id=o.owner_id
      WHERE o.id=c.org_id AND o.owner_id=c.owner_id AND o.status='active' AND m.status='active')
  THEN RETURN NULL; END IF;
  IF c.bound THEN RETURN jsonb_build_object('state','bound'); END IF;
  result:='missing';
 ELSE
  SELECT * INTO a FROM tw_billing_private.annual_unpaid_archive_v1
    WHERE invoice_id=p_invoice AND checkout_id=p_checkout AND claim->>'merchant'='talaworks-annual-v1';
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF EXISTS(SELECT FROM tw_billing_private.annual_late_payment_review_v1
    WHERE invoice_id=p_invoice AND payment_id=p_payment)
  THEN RETURN jsonb_build_object('state','retained'); END IF;
  c:=jsonb_populate_record(NULL::tw_billing_private.annual_checkout_claims_v1,a.claim);
  result:='archived';
 END IF;
 RETURN jsonb_build_object('state',result,'invoiceId',p_invoice,'checkoutId',p_checkout,
  'payableMinor',c.amount,'createdAt',floor(extract(epoch from c.started))::bigint*1000);
END $target$;

CREATE FUNCTION tw_annual_monitoring.queue_recovery_v1(p_body text,p_mac text,p_auth text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC' AS $queue$
DECLARE k bytea; payload jsonb; invoice uuid; org uuid; actor uuid; claim_state jsonb;
BEGIN
 IF session_user<>'tw_annual_monitor' OR current_user<>'postgres'
   OR (octet_length(p_body) BETWEEN 80 AND 1024) IS NOT TRUE
   OR (p_mac ~ '^[0-9a-f]{64}$') IS NOT TRUE OR (p_auth ~ '^[0-9a-f]{64}$') IS NOT TRUE
 THEN RAISE EXCEPTION 'Restricted recovery' USING errcode='42501'; END IF;
 SELECT secret INTO STRICT k FROM tw_annual_monitoring.verifier_v1 WHERE singleton;
 IF extensions.digest(extensions.hmac(convert_to('tw-recovery-v1:'||p_body,'UTF8'),k,'sha256'),'sha256')
      IS DISTINCT FROM extensions.digest(decode(p_auth,'hex'),'sha256')
   OR extensions.digest(extensions.hmac(convert_to(p_body,'UTF8'),k,'sha256'),'sha256')
      IS DISTINCT FROM extensions.digest(decode(p_mac,'hex'),'sha256')
 THEN RAISE EXCEPTION 'Invalid recovery proof' USING errcode='42501'; END IF;
 payload:=p_body::jsonb;
 invoice:=(payload->>'invoice')::uuid;
 IF NOT pg_try_advisory_xact_lock(709381,713) THEN
   RAISE EXCEPTION 'Reconciliation in progress' USING errcode='40001';
 END IF;
 SELECT org_id,owner_id INTO org,actor FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=invoice;
 IF FOUND THEN
   PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m
    ON o.id=m.org_id AND m.principal_id=o.owner_id WHERE o.id=org AND o.owner_id=actor
    AND o.status='active' AND m.status='active' FOR UPDATE OF o,m;
   IF NOT FOUND THEN RAISE EXCEPTION 'Owner unavailable' USING errcode='42501'; END IF;
   PERFORM 1 FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=invoice
    AND org_id=org AND owner_id=actor FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Claim changed' USING errcode='40001'; END IF;
 END IF;
 claim_state:=tw_annual_monitoring.notification_target_v1(invoice,payload->>'checkout',payload->>'payment');
 IF (claim_state->>'state' IN ('missing','archived')) IS NOT TRUE
   OR payload->>'type' IS DISTINCT FROM (CASE WHEN claim_state->>'state'='archived'
       THEN 'talaworks.annual.archived-payment.v1' ELSE 'talaworks.annual.paid.v1' END)
   OR payload->>'merchant' IS DISTINCT FROM 'talaworks-annual-v1'
   OR payload->>'currency' IS DISTINCT FROM 'PHP'
   OR (payload->>'event' ~ '^evt_[A-Za-z0-9_-]{1,128}$') IS NOT TRUE
   OR payload->>'amount' IS DISTINCT FROM claim_state->>'payableMinor'
   OR (to_timestamp((payload->>'issued')::bigint) BETWEEN clock_timestamp()-interval '60 seconds'
       AND clock_timestamp()+interval '10 seconds') IS NOT TRUE
   OR ((payload->>'paid')::bigint*1000 >= (claim_state->>'createdAt')::bigint
       AND to_timestamp((payload->>'paid')::bigint)<=clock_timestamp()) IS NOT TRUE
   OR EXISTS(SELECT FROM tw_billing_private.organization_payment_receipts
       WHERE invoice_id=invoice OR provider_payment_id=payload->>'payment'
        OR provider_checkout_id=payload->>'checkout' OR provider_event_id=payload->>'event')
 THEN RAISE EXCEPTION 'Conflicting recovery' USING errcode='40001'; END IF;
 IF claim_state->>'state'='archived' THEN
   -- A verified payment on a retired order is an exception, never a renewal.
   INSERT INTO tw_billing_private.annual_late_payment_review_v1(invoice_id,payment_id,envelope,mac,received_at)
    VALUES(invoice,payload->>'payment',p_body,p_mac,clock_timestamp()) ON CONFLICT DO NOTHING;
 ELSE
   UPDATE tw_billing_private.annual_checkout_claims_v1
     SET checkout_id=payload->>'checkout',bound=true
     WHERE invoice_id=invoice AND merchant='talaworks-annual-v1' AND NOT bound AND NOT settled
       AND (checkout_id IS NULL OR checkout_id=payload->>'checkout');
   IF NOT FOUND THEN RAISE EXCEPTION 'Claim changed' USING errcode='40001'; END IF;
   INSERT INTO tw_annual_monitoring.evidence_v1(envelope,mac) VALUES(p_body,p_mac);
 END IF;
 RETURN invoice;
END $queue$;
REVOKE ALL ON FUNCTION tw_annual_monitoring.notification_target_v1(uuid,text,text),
 tw_annual_monitoring.queue_recovery_v1(text,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION tw_annual_monitoring.notification_target_v1(uuid,text,text),
 tw_annual_monitoring.queue_recovery_v1(text,text,text) TO tw_annual_monitor;
COMMIT;
