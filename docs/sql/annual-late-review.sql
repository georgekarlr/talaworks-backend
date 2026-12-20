-- Review only, after annual-expiry-review, annual-notification-recovery and storage-checkout.
-- A retired order never becomes a receipt. No refund or checkout is created here.
BEGIN;
SET LOCAL lock_timeout='3s';

-- Serialize new holds with the existing organization lock on checkout creation.
CREATE FUNCTION tw_billing_private.lock_late_payment_v1() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $lock$
BEGIN
 PERFORM 1 FROM tw_identity.organizations o
 JOIN tw_billing_private.annual_unpaid_archive_v1 a ON o.id=(a.claim->>'org_id')::uuid
 WHERE a.invoice_id=NEW.invoice_id FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Missing archived organization'; END IF;
 RETURN NEW;
END $lock$;
REVOKE ALL ON FUNCTION tw_billing_private.lock_late_payment_v1()
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
CREATE TRIGGER lock_late_payment BEFORE INSERT ON tw_billing_private.annual_late_payment_review_v1
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.lock_late_payment_v1();

CREATE INDEX annual_unpaid_org_v1 ON tw_billing_private.annual_unpaid_archive_v1 ((claim->>'org_id'));
CREATE VIEW tw_billing_private.late_payment_queue_v1 WITH (security_barrier=true) AS
 SELECT a.invoice_id,a.checkout_id,l.payment_id,a.case_id AS archive_case,
  (a.claim->>'org_id')::uuid AS org_id,(a.claim->>'amount')::bigint AS amount,
  (l.envelope::jsonb->>'paid')::bigint AS paid_seconds,l.received_at
 FROM tw_billing_private.annual_late_payment_review_v1 l
 JOIN tw_billing_private.annual_unpaid_archive_v1 a USING(invoice_id)
 WHERE l.resolution_case IS NULL;
REVOKE ALL ON tw_billing_private.late_payment_queue_v1 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;

-- Reuse the existing active owner check, projecting only a hold flag.
CREATE FUNCTION tw_identity.reviewed_payment_status_v1(p_org uuid) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $status$
DECLARE status jsonb;
BEGIN
 status:=tw_identity.storage_payment_status_v1(p_org);
 IF EXISTS(SELECT FROM tw_billing_private.annual_unpaid_archive_v1 a
   JOIN tw_billing_private.annual_late_payment_review_v1 l USING(invoice_id)
   WHERE a.claim->>'org_id'=p_org::text AND l.resolution_case IS NULL)
 THEN RETURN (status-'storageOffer')||jsonb_build_object('paymentReview',true); END IF;
 RETURN status;
END $status$;
REVOKE ALL ON FUNCTION tw_identity.reviewed_payment_status_v1(uuid)
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
GRANT EXECUTE ON FUNCTION tw_identity.reviewed_payment_status_v1(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.tw_c2_annual_payment_status(p_org uuid)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_identity.reviewed_payment_status_v1(p_org)
$rpc$;

CREATE TABLE tw_billing_private.late_payment_resolutions_v1(
 case_id uuid PRIMARY KEY,invoice_id uuid NOT NULL,payment_id text NOT NULL UNIQUE,
 refund_id text NOT NULL UNIQUE,envelope text NOT NULL,mac text NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(invoice_id,payment_id) REFERENCES tw_billing_private.annual_late_payment_review_v1(invoice_id,payment_id)
);
ALTER TABLE tw_billing_private.late_payment_resolutions_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.late_payment_resolutions_v1
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
CREATE TRIGGER keep_late_resolution BEFORE UPDATE OR DELETE ON tw_billing_private.late_payment_resolutions_v1
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();

-- A separate support case and fresh, independently checked full refund are
-- both required. The monitor, owner, and public gateway have no release grant.
CREATE FUNCTION tw_billing_private.resolve_late_payment_v1(
 p_invoice uuid,p_payment text,p_case uuid,p_envelope text,p_mac text) RETURNS uuid
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $resolve$
DECLARE k bytea; body jsonb; org uuid; paid jsonb; prior uuid;
 a tw_billing_private.annual_unpaid_archive_v1%rowtype;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR p_invoice IS NULL OR p_case IS NULL
    OR (p_payment ~ '^pay_[A-Za-z0-9_-]{1,150}$') IS NOT TRUE
    OR (octet_length(p_envelope) BETWEEN 80 AND 1200) IS NOT TRUE
    OR (p_mac ~ '^[0-9a-f]{64}$') IS NOT TRUE
 THEN RAISE EXCEPTION 'Restricted late review' USING errcode='42501'; END IF;
 SELECT secret INTO STRICT k FROM tw_annual_monitoring.verifier_v1 WHERE singleton;
 IF extensions.digest(extensions.hmac(convert_to('tw-late-review-v1:'||p_envelope,'UTF8'),k,'sha256'),'sha256')
    IS DISTINCT FROM extensions.digest(decode(p_mac,'hex'),'sha256')
 THEN RAISE EXCEPTION 'Invalid refund proof' USING errcode='42501'; END IF;
 IF NOT pg_try_advisory_xact_lock(709381,713) THEN
   RAISE EXCEPTION 'Reconciliation in progress' USING errcode='40001';
 END IF;
 SELECT * INTO STRICT a FROM tw_billing_private.annual_unpaid_archive_v1 WHERE invoice_id=p_invoice;
 org:=(a.claim->>'org_id')::uuid;
 PERFORM 1 FROM tw_identity.organizations WHERE id=org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Missing archived organization'; END IF;
 SELECT envelope::jsonb,resolution_case INTO STRICT paid,prior
 FROM tw_billing_private.annual_late_payment_review_v1
 WHERE invoice_id=p_invoice AND payment_id=p_payment FOR UPDATE;
 IF prior IS NOT NULL THEN
   IF prior=p_case AND EXISTS(SELECT FROM tw_billing_private.late_payment_resolutions_v1
     WHERE case_id=p_case AND invoice_id=p_invoice AND payment_id=p_payment AND envelope=p_envelope AND mac=p_mac)
   THEN RETURN prior; END IF;
   RAISE EXCEPTION 'Review already closed' USING errcode='40001';
 END IF;
 body:=p_envelope::jsonb;
 IF body->>'type' IS DISTINCT FROM 'talaworks.annual.full-refund.v1'
    OR body->>'merchant' IS DISTINCT FROM 'talaworks-annual-v1'
    OR body->>'currency' IS DISTINCT FROM 'PHP'
    OR body->>'caseId' IS DISTINCT FROM p_case::text
    OR body->>'invoice' IS DISTINCT FROM p_invoice::text
    OR body->>'checkout' IS DISTINCT FROM a.checkout_id
    OR body->>'payment' IS DISTINCT FROM p_payment
    OR body->>'amount' IS DISTINCT FROM a.claim->>'amount'
    OR body->>'paid' IS DISTINCT FROM paid->>'paid'
    OR (body->>'refund' ~ '^[A-Za-z0-9_-]{8,128}$') IS NOT TRUE
    OR (to_timestamp((body->>'issued')::bigint) BETWEEN clock_timestamp()-interval '60 seconds'
         AND clock_timestamp()+interval '10 seconds') IS NOT TRUE
    OR ((body->>'refunded')::bigint BETWEEN (body->>'paid')::bigint AND (body->>'issued')::bigint
        AND to_timestamp((body->>'refunded')::bigint)<=clock_timestamp()) IS NOT TRUE
    OR EXISTS(SELECT FROM tw_billing_private.annual_unpaid_archive_v1 WHERE case_id=p_case)
    OR EXISTS(SELECT FROM tw_billing_private.organization_payment_receipts
      WHERE invoice_id=p_invoice OR provider_checkout_id=a.checkout_id OR provider_payment_id=p_payment)
 THEN RAISE EXCEPTION 'Stale or conflicting refund review' USING errcode='40001'; END IF;
 INSERT INTO tw_billing_private.late_payment_resolutions_v1(case_id,invoice_id,payment_id,refund_id,envelope,mac)
  VALUES(p_case,p_invoice,p_payment,body->>'refund',p_envelope,p_mac);
 UPDATE tw_billing_private.annual_late_payment_review_v1 SET resolution_case=p_case
  WHERE invoice_id=p_invoice AND payment_id=p_payment AND resolution_case IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review changed' USING errcode='40001'; END IF;
 -- Invalidate stale start requests without changing saved quantities or coverage.
 UPDATE tw_billing_private.annual_reviews_v1 SET revision=revision+1,storage_revision=storage_revision+1
  WHERE org_id=org;
 RETURN p_case;
END $resolve$;
REVOKE ALL ON FUNCTION tw_billing_private.resolve_late_payment_v1(uuid,text,uuid,text,text)
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
COMMIT;
