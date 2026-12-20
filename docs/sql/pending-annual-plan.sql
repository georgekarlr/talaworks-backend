-- Keep the owner's outstanding annual package separate from the editable estimate.
-- No checkout identifiers, provider references or authority to unlock a workspace.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
CREATE OR REPLACE FUNCTION tw_identity.annual_payment_status_v1(p_org uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE who uuid:=tw_identity.actor(); history jsonb; pending jsonb; extensions jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=who
  WHERE o.id=p_org AND o.status='active' AND o.owner_id=who AND m.status='active')
 THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;
 SELECT jsonb_build_object('state',CASE WHEN bound THEN 'pending' ELSE 'checking' END,'amount',amount,'started',started,
   'plan',jsonb_build_object('staffSeats',staff,'databaseGb',extra_db,'fileTb',extra_tb))
 INTO pending FROM tw_billing_private.annual_checkout_claims_v1 WHERE org_id=p_org AND owner_id=who AND NOT settled;
 -- A provider timestamp is precise only to the second. Break ties using
 -- the latest paid-through date, just as the locked owner command does.
 SELECT coalesce(jsonb_agg(q.item ORDER BY q.paid DESC,q.ends DESC,q.invoice DESC),'[]'::jsonb) INTO history FROM (
  SELECT r.paid_at AS paid,i.period_end AS ends,i.invoice_id AS invoice,jsonb_build_object('invoiceId',i.invoice_id,'amount',r.paid_minor,'paidAt',r.paid_at,
     'startsAt',i.period_start,'endsAt',i.period_end,'staffSeats',i.billable_members-1,
     'databaseGb',i.additional_database_gb,'fileTb',i.managed_storage_tb) AS item
  FROM tw_billing_private.organization_invoices i JOIN tw_billing_private.organization_payment_receipts r
   ON i.invoice_id=r.invoice_id AND r.currency=i.payable_currency AND r.paid_minor=i.payable_minor AND r.merchant_reference=i.merchant_reference
  JOIN tw_billing_private.organization_checkout_binding b ON b.invoice_id=i.invoice_id
    AND b.checkout_id=r.provider_checkout_id AND b.merchant_reference=i.merchant_reference
  WHERE i.org_id=p_org AND i.payer_id=who AND i.approved_quote_reference NOT LIKE 'storage-v1:%' AND i.interval_months=12 AND r.currency='PHP'
  ORDER BY r.paid_at DESC,i.period_end DESC,i.invoice_id DESC LIMIT 12) q;
 extensions:=tw_billing_private.storage_schedule_v1(p_org,statement_timestamp());
 RETURN jsonb_build_object('organizationId',p_org,'currency','PHP','pending',pending,'receipts',history)||
 CASE WHEN jsonb_array_length(extensions)>0 THEN jsonb_build_object('storageExtensions',extensions) ELSE '{}'::jsonb END;
END $function$;
