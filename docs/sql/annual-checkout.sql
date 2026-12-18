-- First annual purchase only. No browser write grants and no provider keys.
SET LOCAL lock_timeout='5s';
CREATE TABLE tw_billing_private.annual_checkout_claims_v1 (
 invoice_id uuid PRIMARY KEY, claim_id uuid UNIQUE NOT NULL DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 owner_id uuid NOT NULL, revision integer NOT NULL CHECK(revision>0),
 price_version integer NOT NULL REFERENCES tw_billing_private.annual_php_prices_v1(version),
 staff integer NOT NULL CHECK(staff BETWEEN 0 AND 999999999),
 extra_db integer NOT NULL CHECK(extra_db BETWEEN 0 AND 100000),
 extra_tb integer NOT NULL CHECK(extra_tb BETWEEN 0 AND 1000),
 amount bigint NOT NULL CHECK(amount BETWEEN 1 AND 9007199254740991),
 merchant text NOT NULL CHECK(merchant ~ '^[A-Za-z0-9._:-]{1,160}$'),
 started timestamptz NOT NULL DEFAULT clock_timestamp(),
 checkout_id text CHECK(checkout_id ~ '^cs_[A-Za-z0-9_-]{1,150}$'),
 bound boolean NOT NULL DEFAULT false, settled boolean NOT NULL DEFAULT false,
 UNIQUE(merchant,checkout_id), CHECK(NOT bound OR checkout_id IS NOT NULL), CHECK(NOT settled OR bound)
);
CREATE UNIQUE INDEX annual_one_open_v1 ON tw_billing_private.annual_checkout_claims_v1(org_id) WHERE NOT settled;
ALTER TABLE tw_billing_private.annual_checkout_claims_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.annual_checkout_claims_v1 FROM PUBLIC,anon,authenticated,service_role;
CREATE POLICY private_claims_only ON tw_billing_private.annual_checkout_claims_v1 FOR ALL TO PUBLIC USING(false) WITH CHECK(false);

-- Parameters come from the verified server session and trusted merchant configuration.
-- Each call commits separately. A second claim can never authorize another provider POST.
CREATE FUNCTION tw_billing_private.annual_checkout_step_v1(
 p_action text,p_org uuid,p_owner uuid,p_revision integer,p_version integer,p_invoice uuid,
 p_merchant text,p_claim uuid,p_checkout text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $step$
DECLARE c tw_billing_private.annual_checkout_claims_v1%rowtype;
 r tw_billing_private.annual_reviews_v1%rowtype;
 rates tw_billing_private.annual_php_prices_v1%rowtype; total numeric;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR p_action IS NULL OR p_action NOT IN ('claim','resume','observe','finish')
 THEN RAISE EXCEPTION 'Private operation' USING errcode='42501'; END IF;
 IF p_action='claim' THEN LOCK TABLE tw_billing_private.annual_php_prices_v1 IN SHARE MODE; END IF;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m
  ON m.org_id=o.id AND m.principal_id=o.owner_id
  WHERE o.id=p_org AND o.owner_id=p_owner AND o.status='active' AND m.status='active' FOR UPDATE OF o,m;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=p_org)
 THEN RAISE EXCEPTION 'Owner unavailable' USING errcode='42501';END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices WHERE org_id=p_org AND period_end>clock_timestamp())
 THEN RAISE EXCEPTION 'Existing term or invoice' USING errcode='40001';END IF;
 IF p_action='claim' THEN
  SELECT * INTO STRICT rates FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1;
  SELECT * INTO STRICT r FROM tw_billing_private.annual_reviews_v1 WHERE org_id=p_org AND owner_id=p_owner FOR UPDATE;
  IF r.price_version IS DISTINCT FROM rates.version OR p_version IS DISTINCT FROM rates.version
     OR p_revision IS DISTINCT FROM r.revision OR p_claim IS NOT NULL OR p_checkout IS NOT NULL
     OR EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice)
  THEN RAISE EXCEPTION 'Review changed' USING errcode='40001'; END IF;
  total:=rates.base_minor::numeric+rates.seat_minor::numeric*r.staff+rates.database_minor::numeric*r.extra_db+rates.file_minor::numeric*r.extra_tb;
  INSERT INTO tw_billing_private.annual_checkout_claims_v1(invoice_id,org_id,owner_id,revision,price_version,staff,extra_db,extra_tb,amount,merchant)
   VALUES(p_invoice,p_org,p_owner,r.revision,r.price_version,r.staff,r.extra_db,r.extra_tb,total,p_merchant) RETURNING * INTO c;
 ELSE
  SELECT * INTO STRICT c FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=p_invoice AND org_id=p_org
    AND owner_id=p_owner AND merchant=p_merchant AND revision=p_revision AND price_version=p_version AND NOT settled FOR UPDATE;
  IF p_action='resume' AND c.checkout_id IS NULL THEN RAISE EXCEPTION 'Reconcile provider response' USING errcode='40001';END IF;
  IF p_action IN ('observe','finish') THEN
   IF c.claim_id IS DISTINCT FROM p_claim OR p_checkout IS NULL OR
      (c.checkout_id IS NOT NULL AND c.checkout_id<>p_checkout) OR (p_action='finish' AND c.checkout_id IS NULL)
   THEN RAISE EXCEPTION 'Checkout mismatch' USING errcode='40001'; END IF;
   UPDATE tw_billing_private.annual_checkout_claims_v1 SET checkout_id=p_checkout,bound=bound OR p_action='finish'
     WHERE invoice_id=p_invoice;
   RETURN to_jsonb(CASE WHEN p_action='finish' THEN p_invoice::text ELSE p_checkout END);
  END IF;
 END IF;
 RETURN jsonb_build_object('invoiceId',c.invoice_id,'claimId',c.claim_id,'merchantReference',c.merchant,
 'payableMinor',c.amount,'currency','PHP','checkoutId',c.checkout_id);
END $step$;

-- Only after signature verification and independent provider readback. Freeze the
-- annual period at payment, never at the time the owner opened the estimate.
CREATE FUNCTION tw_billing_private.settle_annual_checkout_v1(
 p_invoice uuid,p_merchant text,p_payment text,p_checkout text,p_event text,p_amount bigint,p_currency text,p_paid_at timestamptz)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $settle$
DECLARE c tw_billing_private.annual_checkout_claims_v1%rowtype; oid uuid; ends timestamptz; result uuid;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Private operation' USING errcode='42501';END IF;
 SELECT org_id INTO STRICT oid FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations WHERE id=oid FOR UPDATE;
 SELECT * INTO STRICT c FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=p_invoice AND bound
  AND merchant=p_merchant AND checkout_id=p_checkout AND amount=p_amount FOR UPDATE;
 IF p_currency IS DISTINCT FROM 'PHP' OR p_paid_at IS NULL OR p_paid_at<date_trunc('second',c.started) OR p_paid_at>clock_timestamp()
 OR coalesce(p_payment,'')!~'^pay_[A-Za-z0-9_-]{1,150}$' OR coalesce(p_event,'')!~'^evt_[A-Za-z0-9_-]{1,150}$'
 THEN RAISE EXCEPTION 'Invalid payment' USING errcode='22023';END IF;
 IF NOT c.settled THEN
  PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id
   WHERE o.id=oid AND o.owner_id=c.owner_id AND o.status='active' AND m.status='active' FOR UPDATE OF m;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owner unavailable' USING errcode='42501';END IF;
  ends:=p_paid_at+interval '12 months';
  IF EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices WHERE org_id=oid AND period_start<ends AND period_end>p_paid_at)
  THEN RAISE EXCEPTION 'Overlapping invoice' USING errcode='40001';END IF;
  INSERT INTO tw_billing_private.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,
   additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,payable_currency,payable_minor,
   approved_quote_reference,merchant_reference,created_at)
  VALUES(c.invoice_id,oid,c.owner_id,c.claim_id,1+c.staff,c.extra_db,c.extra_tb,p_paid_at,ends,12,'PHP',c.amount,
   'annual-php:'||c.price_version||':'||c.revision||':'||c.claim_id,c.merchant,date_trunc('second',c.started));
  PERFORM tw_billing_private.bind_approved_checkout(c.invoice_id,c.merchant,c.checkout_id);
 END IF;
 result:=tw_billing_private.apply_confirmed_payment_v4(p_invoice,p_merchant,p_payment,p_checkout,p_event,p_amount,p_currency,p_paid_at);
 IF result IS DISTINCT FROM c.invoice_id THEN RAISE EXCEPTION 'Unconfirmed payment';END IF;
 IF NOT c.settled THEN UPDATE tw_billing_private.annual_checkout_claims_v1 SET settled=true WHERE invoice_id=p_invoice; END IF;
 RETURN result;
END $settle$;

REVOKE ALL ON FUNCTION tw_billing_private.annual_checkout_step_v1(text,uuid,uuid,integer,integer,uuid,text,uuid,text),
 tw_billing_private.settle_annual_checkout_v1(uuid,text,text,text,text,bigint,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION tw_identity.annual_payment_status_v1(p_org uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $status$
DECLARE who uuid:=tw_identity.actor(); history jsonb; pending jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=who
  WHERE o.id=p_org AND o.status='active' AND o.owner_id=who AND m.status='active')
 THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;
 SELECT jsonb_build_object('state',CASE WHEN bound THEN 'pending' ELSE 'checking' END,'amount',amount,'started',started)
 INTO pending FROM tw_billing_private.annual_checkout_claims_v1 WHERE org_id=p_org AND owner_id=who AND NOT settled;
 SELECT coalesce(jsonb_agg(q.item ORDER BY q.paid DESC),'[]'::jsonb) INTO history FROM (
  SELECT r.paid_at AS paid,jsonb_build_object('invoiceId',i.invoice_id,'amount',r.paid_minor,'paidAt',r.paid_at,
     'startsAt',i.period_start,'endsAt',i.period_end,'staffSeats',i.billable_members-1,
     'databaseGb',i.additional_database_gb,'fileTb',i.managed_storage_tb) AS item
  FROM tw_billing_private.organization_invoices i JOIN tw_billing_private.organization_payment_receipts r
   ON i.invoice_id=r.invoice_id AND r.currency=i.payable_currency AND r.paid_minor=i.payable_minor AND r.merchant_reference=i.merchant_reference
  JOIN tw_billing_private.organization_checkout_binding b ON b.invoice_id=i.invoice_id
    AND b.checkout_id=r.provider_checkout_id AND b.merchant_reference=i.merchant_reference
  WHERE i.org_id=p_org AND i.payer_id=who AND i.interval_months=12 AND r.currency='PHP'
  ORDER BY r.paid_at DESC LIMIT 12) q;
 RETURN jsonb_build_object('organizationId',p_org,'currency','PHP','pending',pending,'receipts',history);
END $status$;
CREATE FUNCTION public.tw_c2_annual_payment_status(p_org uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_identity.annual_payment_status_v1(p_org)
$rpc$;
REVOKE ALL ON FUNCTION tw_identity.annual_payment_status_v1(uuid),public.tw_c2_annual_payment_status(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION tw_identity.annual_payment_status_v1(uuid),public.tw_c2_annual_payment_status(uuid) TO authenticated;
