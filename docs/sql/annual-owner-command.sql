-- No checkout authority is granted by installing this migration.
-- Only the private connection may be authorized in a separate rollout.
SET LOCAL lock_timeout='3s';
CREATE FUNCTION tw_annual_monitoring.owner_command_v1(envelope text,mac text)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC' AS $command$
DECLARE
 k bytea; body jsonb; action text; org uuid; principal uuid; invoice uuid;
 expected bigint; last_paid uuid;
 c tw_billing_private.annual_checkout_claims_v1%rowtype;
 r tw_billing_private.annual_reviews_v1%rowtype;
 rates tw_billing_private.annual_php_prices_v1%rowtype;
BEGIN
 IF session_user<>'tw_annual_monitor' OR current_user<>'postgres'
    OR (octet_length(envelope) BETWEEN 80 AND 1024) IS NOT TRUE
    OR (mac ~ '^[0-9a-f]{64}$') IS NOT TRUE
 THEN RAISE EXCEPTION 'Restricted command' USING errcode='42501'; END IF;
 SELECT secret INTO STRICT k FROM tw_annual_monitoring.verifier_v1 WHERE singleton;
 IF extensions.digest(extensions.hmac(convert_to('tw-owner-v1:'||envelope,'UTF8'),k,'sha256'),'sha256')
   IS DISTINCT FROM extensions.digest(decode(mac,'hex'),'sha256')
 THEN RAISE EXCEPTION 'Unauthorized command' USING errcode='42501'; END IF;
 body:=envelope::jsonb;
 action:=body->>'action'; org:=(body->>'organizationId')::uuid; principal:=(body->>'principalId')::uuid;
 invoice:=(body->>'invoice')::uuid; expected:=(body->>'amount')::bigint;
 IF body->>'type' IS DISTINCT FROM 'talaworks.annual.owner.v1'
    OR (action IN ('claim','observe','finish','resume','lookup')) IS NOT TRUE
    OR (to_timestamp((body->>'issued')::bigint) BETWEEN clock_timestamp()-interval '60 seconds'
        AND clock_timestamp()+interval '10 seconds') IS NOT TRUE
    OR (expected BETWEEN 1 AND 9007199254740991) IS NOT TRUE
 THEN RAISE EXCEPTION 'Invalid command' USING errcode='22023'; END IF;
 IF action='claim' THEN LOCK TABLE tw_billing_private.annual_php_prices_v1 IN SHARE MODE; END IF;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m
   ON m.org_id=o.id AND m.principal_id=o.owner_id
   WHERE o.id=org AND o.owner_id=principal AND o.status='active' AND m.status='active' FOR UPDATE OF o,m;
 IF NOT FOUND OR NOT EXISTS(SELECT FROM tw_identity.organization_database_quota_v1 WHERE org_id=org)
 THEN RAISE EXCEPTION 'Owner unavailable' USING errcode='42501'; END IF;

 IF action='claim' THEN
   -- Recheck the review AND the previous receipt under the organization lock.
   -- Keep equal payment timestamps in the same order as annual_payment_status_v1.
   SELECT i.invoice_id INTO last_paid FROM tw_billing_private.organization_invoices i
     JOIN tw_billing_private.organization_payment_receipts p ON i.invoice_id=p.invoice_id
        AND p.currency=i.payable_currency AND p.paid_minor=i.payable_minor AND p.merchant_reference=i.merchant_reference
     JOIN tw_billing_private.organization_checkout_binding b ON b.invoice_id=i.invoice_id
        AND b.checkout_id=p.provider_checkout_id AND b.merchant_reference=i.merchant_reference
     WHERE i.org_id=org AND i.payer_id=principal AND i.approved_quote_reference NOT LIKE 'storage-v1:%'
       AND i.interval_months=12 AND i.payable_currency='PHP'
       ORDER BY p.paid_at DESC,i.period_end DESC,i.invoice_id DESC LIMIT 1;
   SELECT * INTO STRICT rates FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1;
   SELECT * INTO STRICT r FROM tw_billing_private.annual_reviews_v1 WHERE org_id=org AND owner_id=principal FOR UPDATE;
   IF NOT (body ? 'lastInvoice') OR last_paid IS DISTINCT FROM (body->>'lastInvoice')::uuid
      OR invoice IS NULL OR EXISTS(SELECT FROM tw_billing_private.organization_invoices WHERE invoice_id=invoice)
      OR r.price_version IS DISTINCT FROM rates.version OR r.price_version IS DISTINCT FROM (body->>'version')::int
      OR r.revision IS DISTINCT FROM (body->>'revision')::int
      OR expected IS DISTINCT FROM rates.base_minor::numeric+rates.seat_minor::numeric*r.staff+
         rates.database_minor::numeric*r.extra_db+rates.file_minor::numeric*r.extra_tb
   THEN RAISE EXCEPTION 'Review changed' USING errcode='40001'; END IF;
   PERFORM tw_billing_private.next_annual_start_v2(org,clock_timestamp(),r.staff,r.extra_db,r.extra_tb);
   INSERT INTO tw_billing_private.annual_checkout_claims_v1(invoice_id,org_id,owner_id,revision,price_version,staff,extra_db,extra_tb,amount,merchant)
     VALUES(invoice,org,principal,r.revision,r.price_version,r.staff,r.extra_db,r.extra_tb,expected,'talaworks-annual-v1') RETURNING * INTO c;
 ELSE
   SELECT * INTO STRICT c FROM tw_billing_private.annual_checkout_claims_v1
     WHERE org_id=org AND owner_id=principal AND amount=expected AND merchant='talaworks-annual-v1' AND NOT settled FOR UPDATE;
   IF action='lookup' THEN
     IF c.started IS DISTINCT FROM (body->>'started')::timestamptz
     THEN RAISE EXCEPTION 'Claim changed' USING errcode='40001'; END IF;
     RETURN jsonb_build_object('invoiceId',c.invoice_id,'checkoutId',c.checkout_id,'payableMinor',c.amount,
       'createdAt',floor(extract(epoch from c.started))::bigint*1000,'revision',c.revision,'version',c.price_version,'bound',c.bound);
   END IF;
   IF c.invoice_id IS DISTINCT FROM invoice OR c.revision IS DISTINCT FROM (body->>'revision')::int
      OR c.price_version IS DISTINCT FROM (body->>'version')::int
      OR (action='resume' AND c.checkout_id IS NULL)
   THEN RAISE EXCEPTION 'Claim changed' USING errcode='40001'; END IF;
   IF action IN ('observe','finish') THEN
     IF c.claim_id IS DISTINCT FROM (body->>'claim')::uuid OR body->>'checkout' IS NULL
       OR (c.checkout_id IS NOT NULL AND c.checkout_id IS DISTINCT FROM body->>'checkout')
       OR (action='finish' AND c.checkout_id IS NULL)
     THEN RAISE EXCEPTION 'Checkout mismatch' USING errcode='40001'; END IF;
     UPDATE tw_billing_private.annual_checkout_claims_v1 SET checkout_id=body->>'checkout',bound=bound OR action='finish'
       WHERE invoice_id=c.invoice_id;
     RETURN to_jsonb(CASE WHEN action='finish' THEN invoice::text ELSE body->>'checkout' END);
   END IF;
   PERFORM tw_billing_private.next_annual_start_v2(org,clock_timestamp(),c.staff,c.extra_db,c.extra_tb);
 END IF;
 RETURN jsonb_build_object('invoiceId',c.invoice_id,'claimId',c.claim_id,'merchantReference',c.merchant,
   'payableMinor',c.amount,'currency','PHP','checkoutId',c.checkout_id);
END $command$;
REVOKE ALL ON FUNCTION tw_annual_monitoring.owner_command_v1(text,text)
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
