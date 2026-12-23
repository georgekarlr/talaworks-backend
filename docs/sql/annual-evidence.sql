-- Owner-only settlement. No grants on billing tables or administrative routines.
SET LOCAL lock_timeout='3s';
CREATE TABLE tw_annual_monitoring.verifier_v1 (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 secret bytea NOT NULL CHECK(octet_length(secret)=32)
);
CREATE TABLE tw_annual_monitoring.evidence_v1 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 envelope text NOT NULL CHECK(octet_length(envelope) BETWEEN 80 AND 1024),
 mac text NOT NULL CHECK(mac ~ '^[0-9a-f]{64}$'),
 arrived_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX annual_evidence_arrival ON tw_annual_monitoring.evidence_v1(arrived_at);
CREATE TABLE tw_annual_monitoring.outcomes_v1 (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 last_run timestamptz NOT NULL,
 settled bigint NOT NULL, rejected bigint NOT NULL, errors bigint NOT NULL
);
ALTER TABLE tw_annual_monitoring.verifier_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_annual_monitoring.evidence_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_annual_monitoring.outcomes_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_annual_monitoring FROM PUBLIC,anon,authenticated,service_role;
GRANT INSERT(envelope,mac) ON tw_annual_monitoring.evidence_v1 TO tw_annual_monitor;
CREATE POLICY append_only ON tw_annual_monitoring.evidence_v1 FOR INSERT TO tw_annual_monitor
 WITH CHECK(session_user='tw_annual_monitor' AND current_user='tw_annual_monitor');

-- Process only short-lived evidence signed by the independent provider reader.
-- A replay cannot activate a second term: only a still-open exact claim qualifies.
CREATE FUNCTION tw_annual_monitoring.process_v1() RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $body$
DECLARE
 item record; payload jsonb; k bytea; result uuid; invoice uuid;
 good integer:=0; bad integer:=0; failed integer:=0;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN
   RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';
 END IF;
 IF NOT pg_try_advisory_xact_lock(709381,713) THEN RETURN; END IF;
 SELECT secret INTO STRICT k FROM tw_annual_monitoring.verifier_v1 WHERE singleton;
 FOR item IN SELECT * FROM tw_annual_monitoring.evidence_v1
   ORDER BY arrived_at,id LIMIT 40 FOR UPDATE SKIP LOCKED LOOP
   BEGIN
     IF extensions.digest(extensions.hmac(convert_to(item.envelope,'UTF8'),k,'sha256'),'sha256')
       IS DISTINCT FROM extensions.digest(decode(item.mac,'hex'),'sha256') THEN
       RAISE EXCEPTION 'Invalid proof' USING errcode='22023';
     END IF;
     payload:=item.envelope::jsonb;
     invoice:=(payload->>'invoice')::uuid;
     IF payload->>'type' IS DISTINCT FROM 'talaworks.annual.paid.v1'
        OR payload->>'merchant' IS DISTINCT FROM 'talaworks-annual-v1'
        OR payload->>'currency' IS DISTINCT FROM 'PHP'
        OR (to_timestamp((payload->>'issued')::bigint) BETWEEN clock_timestamp()-interval '15 minutes'
             AND clock_timestamp()+interval '30 seconds') IS NOT TRUE
        OR NOT EXISTS(SELECT 1 FROM tw_annual_monitoring.pending_v1
              WHERE invoice_id=invoice AND checkout_id=payload->>'checkout' AND amount=(payload->>'amount')::bigint)
     THEN RAISE EXCEPTION 'Stale or unmatched proof' USING errcode='22023'; END IF;
   EXCEPTION WHEN data_exception THEN
     DELETE FROM tw_annual_monitoring.evidence_v1 WHERE id=item.id;
     bad:=bad+1;
     CONTINUE;
   END;
   BEGIN
     result:=tw_billing_private.settle_annual_checkout_v1(invoice,'talaworks-annual-v1',
       payload->>'payment',payload->>'checkout',payload->>'event',(payload->>'amount')::bigint,'PHP',
       to_timestamp((payload->>'paid')::bigint));
     IF result IS DISTINCT FROM invoice THEN RAISE EXCEPTION 'Unconfirmed settlement'; END IF;
     DELETE FROM tw_annual_monitoring.evidence_v1 WHERE id=item.id;
     good:=good+1;
   EXCEPTION WHEN OTHERS THEN
     -- No receipt is assumed. Retry until expiry, then rely on a fresh readback.
     failed:=failed+1;
   END;
 END LOOP;
 INSERT INTO tw_annual_monitoring.outcomes_v1 AS prior(singleton,last_run,settled,rejected,errors)
 VALUES(true,clock_timestamp(),good,bad,failed) ON CONFLICT(singleton) DO UPDATE
 SET last_run=excluded.last_run,settled=prior.settled+excluded.settled,
     rejected=prior.rejected+excluded.rejected,errors=prior.errors+excluded.errors;
END $body$;
REVOKE ALL ON FUNCTION tw_annual_monitoring.process_v1() FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
