-- Review migration only. No public RPC, monitor release privilege or scheduled cleanup.
-- Keep the complete claim in a restricted archive. It is never marked as paid.
BEGIN;
SET LOCAL lock_timeout='3s';
CREATE TABLE tw_billing_private.annual_unpaid_archive_v1 (
 invoice_id uuid PRIMARY KEY, checkout_id text UNIQUE NOT NULL, case_id uuid UNIQUE NOT NULL,
 claim jsonb NOT NULL, proof text NOT NULL, mac text NOT NULL,
 archived_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE tw_billing_private.annual_unpaid_archive_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.annual_unpaid_archive_v1 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;

-- Retain a genuine payment proof that crossed the archive transaction.
-- Only the existing owner-run evidence processor can populate this record.
CREATE TABLE tw_billing_private.annual_late_payment_review_v1 (
 invoice_id uuid NOT NULL REFERENCES tw_billing_private.annual_unpaid_archive_v1(invoice_id),
 payment_id text NOT NULL, envelope text NOT NULL, mac text NOT NULL,
 received_at timestamptz NOT NULL, resolution_case uuid,
 PRIMARY KEY(invoice_id,payment_id)
);
ALTER TABLE tw_billing_private.annual_late_payment_review_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.annual_late_payment_review_v1 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
CREATE FUNCTION tw_billing_private.retain_late_annual_proof_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $late$
DECLARE payload jsonb; k bytea;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RETURN OLD; END IF;
 BEGIN
   payload:=OLD.envelope::jsonb;
 EXCEPTION WHEN data_exception THEN RETURN OLD;
 END;
 IF payload->>'type' IS DISTINCT FROM 'talaworks.annual.paid.v1'
   OR payload->>'merchant' IS DISTINCT FROM 'talaworks-annual-v1'
   OR payload->>'currency' IS DISTINCT FROM 'PHP'
   OR (payload->>'payment' ~ '^pay_[A-Za-z0-9_-]{1,150}$') IS NOT TRUE
 THEN RETURN OLD; END IF;
 IF NOT EXISTS(SELECT FROM tw_billing_private.annual_unpaid_archive_v1 WHERE checkout_id=payload->>'checkout')
 THEN RETURN OLD; END IF;
 SELECT secret INTO STRICT k FROM tw_annual_monitoring.verifier_v1 WHERE singleton;
 IF extensions.digest(extensions.hmac(convert_to(OLD.envelope,'UTF8'),k,'sha256'),'sha256')
    IS DISTINCT FROM extensions.digest(decode(OLD.mac,'hex'),'sha256') THEN RETURN OLD; END IF;
 INSERT INTO tw_billing_private.annual_late_payment_review_v1(invoice_id,payment_id,envelope,mac,received_at)
 SELECT a.invoice_id,payload->>'payment',OLD.envelope,OLD.mac,OLD.arrived_at
 FROM tw_billing_private.annual_unpaid_archive_v1 a WHERE a.invoice_id::text=payload->>'invoice'
   AND a.checkout_id=payload->>'checkout' AND a.claim->>'amount'=payload->>'amount'
 ON CONFLICT DO NOTHING;
 RETURN OLD;
END $late$;
REVOKE ALL ON FUNCTION tw_billing_private.retain_late_annual_proof_v1() FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
CREATE TRIGGER retain_late_annual_proof AFTER DELETE ON tw_annual_monitoring.evidence_v1
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.retain_late_annual_proof_v1();

-- Moving an unpaid claim must never let a stale request recycle its identifiers.
CREATE FUNCTION tw_billing_private.guard_archived_annual_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $guard$
BEGIN
 IF EXISTS(SELECT FROM tw_billing_private.annual_unpaid_archive_v1
   WHERE invoice_id=NEW.invoice_id OR checkout_id=NEW.checkout_id)
 THEN RAISE EXCEPTION 'Retired checkout' USING errcode='40001'; END IF;
 IF TG_OP='INSERT' AND EXISTS(SELECT FROM tw_billing_private.annual_late_payment_review_v1 l
    JOIN tw_billing_private.annual_unpaid_archive_v1 a USING(invoice_id)
    WHERE l.resolution_case IS NULL AND a.claim->>'org_id'=NEW.org_id::text)
 THEN RAISE EXCEPTION 'Payment review required' USING errcode='40001'; END IF;
 RETURN NEW;
END $guard$;
REVOKE ALL ON FUNCTION tw_billing_private.guard_archived_annual_v1() FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
CREATE TRIGGER guard_archived_annual AFTER INSERT OR UPDATE OF invoice_id,checkout_id
 ON tw_billing_private.annual_checkout_claims_v1
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.guard_archived_annual_v1();

-- Only a billing administrator can submit a reviewed case and independently
-- signed, fresh provider read. Elapsed time alone never authorizes release.
CREATE FUNCTION tw_billing_private.archive_unpaid_annual_v1(
 p_invoice uuid,p_case uuid,p_envelope text,p_mac text) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $archive$
DECLARE
 k bytea; payload jsonb; org uuid; actor uuid;
 c tw_billing_private.annual_checkout_claims_v1%rowtype;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR p_case IS NULL OR p_invoice IS NULL
    OR (octet_length(p_envelope) BETWEEN 80 AND 1024) IS NOT TRUE
    OR (p_mac ~ '^[0-9a-f]{64}$') IS NOT TRUE
 THEN RAISE EXCEPTION 'Restricted expiry review' USING errcode='42501'; END IF;
 SELECT secret INTO STRICT k FROM tw_annual_monitoring.verifier_v1 WHERE singleton;
 IF extensions.digest(extensions.hmac(convert_to('tw-expiry-v1:'||p_envelope,'UTF8'),k,'sha256'),'sha256')
    IS DISTINCT FROM extensions.digest(decode(p_mac,'hex'),'sha256')
 THEN RAISE EXCEPTION 'Invalid expiry proof' USING errcode='42501'; END IF;
 payload:=p_envelope::jsonb;
 SELECT org_id,owner_id INTO STRICT org,actor FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=p_invoice;
 -- Use the same lock order as owner commands. Serialize with the settlement
 -- job and block evidence inserts while checking for a queued confirmation.
 IF NOT pg_try_advisory_xact_lock(709381,713) THEN
   RAISE EXCEPTION 'Reconciliation in progress' USING errcode='40001';
 END IF;
 LOCK TABLE tw_annual_monitoring.evidence_v1 IN SHARE MODE;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m
   ON o.id=m.org_id AND o.owner_id=m.principal_id
   WHERE o.id=org AND o.owner_id=actor AND o.status='active' AND m.status='active' FOR UPDATE OF o,m;
 IF NOT FOUND THEN RAISE EXCEPTION 'Owner unavailable' USING errcode='42501'; END IF;
 SELECT * INTO STRICT c FROM tw_billing_private.annual_checkout_claims_v1
   WHERE invoice_id=p_invoice AND org_id=org AND owner_id=actor AND merchant='talaworks-annual-v1'
    AND checkout_id IS NOT NULL AND NOT settled FOR UPDATE;
 IF payload->>'type' IS DISTINCT FROM 'talaworks.annual.expired-unpaid.v1'
    OR payload->>'currency' IS DISTINCT FROM 'PHP'
    OR payload->>'merchant' IS DISTINCT FROM c.merchant
    OR payload->>'caseId' IS DISTINCT FROM p_case::text
    OR payload->>'invoice' IS DISTINCT FROM c.invoice_id::text
    OR payload->>'checkout' IS DISTINCT FROM c.checkout_id
    OR (payload->>'amount')::bigint IS DISTINCT FROM c.amount
    OR (payload->>'started')::bigint IS DISTINCT FROM floor(extract(epoch FROM c.started))::bigint*1000
    OR (to_timestamp((payload->>'issued')::bigint) BETWEEN clock_timestamp()-interval '60 seconds'
        AND clock_timestamp()+interval '10 seconds') IS NOT TRUE
    OR EXISTS(SELECT FROM tw_annual_monitoring.evidence_v1 e
       WHERE e.envelope::jsonb->>'invoice'=p_invoice::text OR e.envelope::jsonb->>'checkout'=c.checkout_id)
    OR EXISTS(SELECT FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice)
    OR EXISTS(SELECT FROM tw_billing_private.organization_checkout_binding WHERE invoice_id=p_invoice OR checkout_id=c.checkout_id)
    OR EXISTS(SELECT FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=p_invoice OR provider_checkout_id=c.checkout_id)
 THEN RAISE EXCEPTION 'Stale or conflicting expiry review' USING errcode='40001'; END IF;

 -- Invalidate all open start forms, preserving even a newer edited estimate.
 UPDATE tw_billing_private.annual_reviews_v1 SET revision=revision+1
   WHERE org_id=org AND owner_id=actor AND revision<2147483646;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review changed' USING errcode='40001'; END IF;
 INSERT INTO tw_billing_private.annual_unpaid_archive_v1(invoice_id,checkout_id,case_id,claim,proof,mac)
 VALUES(c.invoice_id,c.checkout_id,p_case,to_jsonb(c),p_envelope,p_mac);
 DELETE FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=c.invoice_id AND NOT settled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Claim changed' USING errcode='40001'; END IF;
 RETURN c.invoice_id;
END $archive$;
REVOKE ALL ON FUNCTION tw_billing_private.archive_unpaid_annual_v1(uuid,uuid,text,text)
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
COMMIT;
