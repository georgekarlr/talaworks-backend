-- Manual-only deployment. Apply in a single transaction once the API has
-- released the monitor service and its connection pool. Never cascade.
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '25s';

DO $retire$
DECLARE job bigint;
BEGIN
 SELECT jobid INTO STRICT job FROM cron.job
 WHERE jobname = 'talaworks-verified-annual-v1'
 AND command LIKE '%tw_annual_monitoring.process_v1%';
 IF NOT cron.unschedule(job) THEN RAISE EXCEPTION 'Monitor job still scheduled'; END IF;

 LOCK TABLE tw_billing_private.annual_checkout_claims_v1,
   tw_billing_private.organization_invoices,
   tw_billing_private.organization_checkout_binding,
   tw_billing_private.organization_payment_receipts,
   tw_billing_private.organization_entitlement,
   tw_billing_private.storage_terms_v1,
   tw_billing_private.payment_ingress_key_v4,
   tw_annual_monitoring.evidence_v1, tw_annual_monitoring.outcomes_v1
 IN SHARE ROW EXCLUSIVE MODE;

 IF EXISTS(SELECT FROM tw_billing_private.annual_checkout_claims_v1)
    OR EXISTS(SELECT FROM tw_billing_private.organization_checkout_binding)
    OR EXISTS(SELECT FROM tw_billing_private.organization_invoices)
    OR EXISTS(SELECT FROM tw_billing_private.organization_payment_receipts)
    OR EXISTS(SELECT FROM tw_billing_private.organization_entitlement)
    OR EXISTS(SELECT FROM tw_billing_private.storage_terms_v1)
    OR EXISTS(SELECT FROM tw_annual_monitoring.evidence_v1)
    OR EXISTS(SELECT FROM tw_annual_monitoring.outcomes_v1 WHERE settled<>0 OR rejected<>0 OR errors<>0)
 THEN RAISE EXCEPTION 'Payment history or pending work requires reconciliation'; END IF;
 IF EXISTS (SELECT FROM pg_stat_activity WHERE usename='tw_annual_monitor' AND state IS DISTINCT FROM 'idle')
 THEN RAISE EXCEPTION 'A monitor operation is still in progress'; END IF;
END
$retire$;

DROP FUNCTION public.tw_payment_confirmed_event_v4(text,text);
DROP FUNCTION tw_annual_monitoring.owner_command_v1(text,text);
DROP FUNCTION tw_annual_monitoring.process_v1();
DROP VIEW tw_annual_monitoring.pending_v1;
DROP TABLE tw_annual_monitoring.evidence_v1;
DROP TABLE tw_annual_monitoring.outcomes_v1;
DROP TABLE tw_annual_monitoring.verifier_v1;
DROP SCHEMA tw_annual_monitoring;

DROP FUNCTION tw_billing_private.post_confirmed_organization_payment(uuid,text,text,text,text,bigint,text,timestamptz);
DROP FUNCTION tw_billing_private.settle_annual_checkout_v1(uuid,text,text,text,text,bigint,text,timestamptz);
DROP FUNCTION tw_billing_private.annual_checkout_step_v1(text,uuid,uuid,integer,integer,uuid,text,uuid,text);
DROP FUNCTION tw_billing_private.apply_confirmed_payment_v4(uuid,text,text,text,text,bigint,text,timestamptz);
DROP FUNCTION tw_billing_private.bind_approved_checkout(uuid,text,text);
DROP FUNCTION tw_billing_private.credit_storage_v1(uuid);
DROP FUNCTION tw_billing_private.issue_annual_workspace_invoice_v1(uuid,uuid,uuid,integer,integer,timestamptz,integer,bigint,text,text);
DROP FUNCTION tw_billing_private.issue_approved_organization_invoice(uuid,uuid,uuid,integer,integer,timestamptz,integer,bigint,text,text);
DROP FUNCTION tw_billing_private.next_annual_start_v2(uuid,timestamptz,integer,integer,integer);
DROP FUNCTION tw_billing_private.addon_renewal_allowed_v1(uuid,uuid);
DROP TABLE tw_billing_private.payment_ingress_key_v4;

-- Keep the read models, immutable tables and conflict checks used by
-- organization access, status and quotas. Refuse any new provider receipt.
ALTER TABLE tw_billing_private.organization_payment_receipts
 DROP CONSTRAINT organization_payment_receipts_provider_check,
 ADD CONSTRAINT manual_only_no_online_receipts CHECK (false);

REVOKE CONNECT ON DATABASE postgres FROM tw_annual_monitor;
DROP ROLE tw_annual_monitor;
