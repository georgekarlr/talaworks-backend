-- Apply after annual-checkout.sql and seated-staff-capacity.sql.
-- Annual coverage is half open. A renewal changes duration only.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

CREATE FUNCTION tw_billing_private.annual_coverage_v2(p_org uuid,p_at timestamptz)
RETURNS TABLE(invoice_id uuid,starts_at timestamptz,ends_at timestamptz,staff_seats integer,extra_db integer,extra_tb integer)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $coverage$
 WITH RECURSIVE paid AS MATERIALIZED (
  SELECT i.invoice_id,i.period_start,i.period_end,i.billable_members-1 AS seats,
   i.additional_database_gb AS db,i.managed_storage_tb AS tb
  FROM tw_billing_private.organization_invoices i
  JOIN tw_billing_private.organization_payment_receipts r ON i.invoice_id=r.invoice_id
   AND i.merchant_reference=r.merchant_reference AND i.payable_minor=r.paid_minor AND i.payable_currency=r.currency
  JOIN tw_billing_private.organization_checkout_binding c ON c.invoice_id=i.invoice_id
   AND c.merchant_reference=i.merchant_reference AND c.checkout_id=r.provider_checkout_id
  WHERE i.org_id=p_org AND i.interval_months=12 AND i.period_end=i.period_start+interval '12 months'
   AND i.period_end>p_at AND r.paid_at<=p_at
 ), chain AS (
  SELECT p.*,p.period_end AS through_at FROM tw_billing_private.organization_entitlement e
  JOIN paid p ON p.invoice_id=e.invoice_id WHERE e.org_id=p_org
  UNION ALL
  SELECT p.*,s.through_at FROM chain s JOIN paid p ON p.period_end=s.period_start
   AND (p.seats,p.db,p.tb)=(s.seats,s.db,s.tb) WHERE s.period_start>p_at
 )
 SELECT c.invoice_id,c.period_start,c.through_at,c.seats,c.db,c.tb
 FROM chain c WHERE c.period_start<=p_at AND p_at<c.period_end
$coverage$;

-- The caller holds the organization row lock. Refuse to skip an unpaid invoice
-- or silently change the bundle during a renewal.
CREATE FUNCTION tw_billing_private.next_annual_start_v2(p_org uuid,p_at timestamptz,p_staff integer,p_db integer,p_tb integer)
RETURNS timestamptz LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $start$
DECLARE term record; starts timestamptz:=p_at;
BEGIN
 SELECT * INTO term FROM tw_billing_private.annual_coverage_v2(p_org,p_at);
 IF FOUND THEN
  IF (term.staff_seats,term.extra_db,term.extra_tb) IS DISTINCT FROM (p_staff,p_db,p_tb)
  THEN RAISE EXCEPTION 'Renew the current package separately from capacity changes' USING errcode='40001'; END IF;
  starts:=term.ends_at;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices i WHERE i.org_id=p_org AND i.period_end>starts)
 THEN RAISE EXCEPTION 'An existing invoice needs review' USING errcode='40001'; END IF;
 RETURN starts;
END $start$;

REVOKE ALL ON FUNCTION tw_billing_private.annual_coverage_v2(uuid,timestamptz),
 tw_billing_private.next_annual_start_v2(uuid,timestamptz,integer,integer,integer)
 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION tw_billing_private.annual_term_v1(p_org uuid)
 RETURNS TABLE(ends_at timestamp with time zone, staff_seats integer, file_bytes bigint, database_bytes bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT a.ends_at,a.staff_seats,1000000000::bigint+a.extra_tb::bigint*1000000000000,
  (1::bigint+a.extra_db)*1000000000
 FROM tw_billing_private.annual_coverage_v2(p_org,statement_timestamp()) a
$function$;

CREATE OR REPLACE FUNCTION tw_billing_private.paid_database_term_matches_v2(p_org uuid, p_additional integer)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM tw_billing_private.annual_coverage_v2(p_org,clock_timestamp()) a
  WHERE a.extra_db=p_additional AND a.extra_tb=0)
$function$;

CREATE OR REPLACE FUNCTION tw_billing_private.paid_managed_bytes_v3(p_org uuid, p_additional integer)
 RETURNS bigint
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT 1000000000::bigint+a.extra_tb::bigint*1000000000000
 FROM tw_billing_private.annual_coverage_v2(p_org,clock_timestamp()) a WHERE a.extra_db=p_additional
$function$;

CREATE OR REPLACE FUNCTION tw_billing_private.current_organization_entitlement(p_org uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object(
  'organizationId',i.org_id,'invoiceId',i.invoice_id,'periodStart',i.period_start,'periodEnd',coalesce(a.ends_at,i.period_end),
  'active',a.invoice_id IS NOT NULL,
  'additionalDatabaseGb',i.additional_database_gb,
  'databaseLimitBytes',(1::bigint+i.additional_database_gb)*1000000000::bigint,
  'managedStorageTb',i.managed_storage_tb,
  'managedStorageLimitBytes',1000000000::bigint+i.managed_storage_tb::bigint*1000000000000::bigint
 )
 FROM tw_billing_private.organization_entitlement e
 LEFT JOIN tw_billing_private.annual_coverage_v2(p_org,statement_timestamp()) a ON true
 JOIN tw_billing_private.organization_invoices i ON i.org_id=e.org_id AND i.invoice_id=coalesce(a.invoice_id,e.invoice_id)
 JOIN tw_billing_private.organization_payment_receipts r ON r.invoice_id=i.invoice_id
 WHERE e.org_id=p_org
$function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.annual_checkout_step_v1(p_action text, p_org uuid, p_owner uuid, p_revision integer, p_version integer, p_invoice uuid, p_merchant text, p_claim uuid, p_checkout text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
 IF p_action='claim' THEN
  SELECT * INTO STRICT rates FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1;
  SELECT * INTO STRICT r FROM tw_billing_private.annual_reviews_v1 WHERE org_id=p_org AND owner_id=p_owner FOR UPDATE;
  IF r.price_version IS DISTINCT FROM rates.version OR p_version IS DISTINCT FROM rates.version
     OR p_revision IS DISTINCT FROM r.revision OR p_claim IS NOT NULL OR p_checkout IS NOT NULL
     OR EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice)
  THEN RAISE EXCEPTION 'Review changed' USING errcode='40001'; END IF;
  PERFORM tw_billing_private.next_annual_start_v2(p_org,clock_timestamp(),r.staff,r.extra_db,r.extra_tb);
  total:=rates.base_minor::numeric+rates.seat_minor::numeric*r.staff+rates.database_minor::numeric*r.extra_db+rates.file_minor::numeric*r.extra_tb;
  INSERT INTO tw_billing_private.annual_checkout_claims_v1(invoice_id,org_id,owner_id,revision,price_version,staff,extra_db,extra_tb,amount,merchant)
   VALUES(p_invoice,p_org,p_owner,r.revision,r.price_version,r.staff,r.extra_db,r.extra_tb,total,p_merchant) RETURNING * INTO c;
 ELSE
  SELECT * INTO STRICT c FROM tw_billing_private.annual_checkout_claims_v1 WHERE invoice_id=p_invoice AND org_id=p_org
    AND owner_id=p_owner AND merchant=p_merchant AND revision=p_revision AND price_version=p_version AND NOT settled FOR UPDATE;
  PERFORM tw_billing_private.next_annual_start_v2(p_org,clock_timestamp(),c.staff,c.extra_db,c.extra_tb);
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
END $function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.settle_annual_checkout_v1(p_invoice uuid, p_merchant text, p_payment text, p_checkout text, p_event text, p_amount bigint, p_currency text, p_paid_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE c tw_billing_private.annual_checkout_claims_v1%rowtype; oid uuid; starts timestamptz; ends timestamptz; result uuid;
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
  starts:=tw_billing_private.next_annual_start_v2(oid,p_paid_at,c.staff,c.extra_db,c.extra_tb);
  ends:=starts+interval '12 months';
  INSERT INTO tw_billing_private.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,
   additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,payable_currency,payable_minor,
   approved_quote_reference,merchant_reference,created_at)
  VALUES(c.invoice_id,oid,c.owner_id,c.claim_id,1+c.staff,c.extra_db,c.extra_tb,starts,ends,12,'PHP',c.amount,
   'annual-php:'||c.price_version||':'||c.revision||':'||c.claim_id,c.merchant,date_trunc('second',c.started));
  PERFORM tw_billing_private.bind_approved_checkout(c.invoice_id,c.merchant,c.checkout_id);
 END IF;
 result:=tw_billing_private.apply_confirmed_payment_v4(p_invoice,p_merchant,p_payment,p_checkout,p_event,p_amount,p_currency,p_paid_at);
 IF result IS DISTINCT FROM c.invoice_id THEN RAISE EXCEPTION 'Unconfirmed payment';END IF;
 IF NOT c.settled THEN UPDATE tw_billing_private.annual_checkout_claims_v1 SET settled=true WHERE invoice_id=p_invoice; END IF;
 RETURN result;
END $function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.apply_confirmed_payment_v4(p_invoice uuid, p_merchant_ref text, p_payment_id text, p_checkout_id text, p_event_id text, p_paid_minor bigint, p_currency text, p_paid_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE i tw_billing_private.organization_invoices%rowtype;r tw_billing_private.organization_payment_receipts%rowtype;prior_end timestamptz;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations WHERE id=i.org_id FOR UPDATE;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=i.org_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF p_merchant_ref IS DISTINCT FROM i.merchant_reference OR p_paid_minor IS DISTINCT FROM i.payable_minor OR p_currency IS DISTINCT FROM i.payable_currency OR p_paid_at IS NULL OR p_paid_at<i.created_at OR p_paid_at>clock_timestamp() THEN RAISE EXCEPTION 'Payment evidence mismatch' USING errcode='22023';END IF;
 SELECT * INTO r FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=p_invoice;
 IF FOUND THEN
  IF (r.merchant_reference,r.provider_payment_id,r.provider_checkout_id,r.provider_event_id,r.paid_minor,r.currency,r.paid_at) IS DISTINCT FROM (p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at) THEN RAISE EXCEPTION 'Payment receipt conflict' USING errcode='40001';END IF;
  RETURN p_invoice;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding c WHERE c.invoice_id=p_invoice AND c.merchant_reference=p_merchant_ref AND c.checkout_id=p_checkout_id) THEN RAISE EXCEPTION 'Unbound checkout' USING errcode='42501';END IF;
 -- A future invoice must be a contiguous, unchanged, privately reserved renewal.
 IF i.period_end<=clock_timestamp() OR (i.period_start>clock_timestamp() AND NOT EXISTS(
   SELECT 1 FROM tw_billing_private.annual_coverage_v2(i.org_id,p_paid_at) a
   JOIN tw_billing_private.annual_checkout_claims_v1 c ON c.invoice_id=i.invoice_id AND c.org_id=i.org_id
    AND c.owner_id=i.payer_id AND c.bound AND NOT c.settled AND c.checkout_id=p_checkout_id
    AND c.merchant=p_merchant_ref AND c.claim_id=i.request_key AND c.amount=i.payable_minor
   WHERE a.ends_at=i.period_start AND i.interval_months=12
    AND i.period_end=((i.period_start AT TIME ZONE 'UTC')+interval '12 months') AT TIME ZONE 'UTC'
    AND (a.staff_seats,a.extra_db,a.extra_tb)=(i.billable_members-1,i.additional_database_gb,i.managed_storage_tb)
  )) THEN RAISE EXCEPTION 'Payment term needs reconciliation' USING errcode='40001';END IF;
 SELECT old.period_end INTO prior_end FROM tw_billing_private.organization_entitlement e JOIN tw_billing_private.organization_invoices old ON old.invoice_id=e.invoice_id WHERE e.org_id=i.org_id;
 IF prior_end IS NOT NULL AND prior_end>i.period_start THEN RAISE EXCEPTION 'Entitlement term conflict' USING errcode='40001';END IF;
 INSERT INTO tw_billing_private.organization_payment_receipts(invoice_id,provider,merchant_reference,provider_payment_id,provider_checkout_id,provider_event_id,paid_minor,currency,paid_at)
 VALUES(p_invoice,'paymongo',p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at);
 INSERT INTO tw_billing_private.organization_entitlement(org_id,invoice_id) VALUES(i.org_id,p_invoice)
 ON CONFLICT(org_id) DO UPDATE SET invoice_id=excluded.invoice_id;
 -- Set the exact purchased amount, never add it repeatedly. Do not enable
 -- hard enforcement, file capacity, billing status or deletion here.
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=i.additional_database_gb WHERE org_id=i.org_id;
 RETURN p_invoice;
END $function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.subscription_summary_v1(p_org uuid, p_actor uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('access',tw_billing_private.access_v1(o.id,p_actor)) ||
 CASE WHEN p_actor=o.owner_id THEN jsonb_build_object(
  'staffSeats',coalesce(t.staff_seats,0),'expiresAt',coalesce(t.ends_at,(
   SELECT i.period_end FROM tw_billing_private.organization_entitlement e
   JOIN tw_billing_private.organization_invoices i ON i.invoice_id=e.invoice_id AND i.org_id=e.org_id
   JOIN tw_billing_private.organization_payment_receipts r ON r.invoice_id=i.invoice_id
   WHERE e.org_id=o.id AND i.period_end<=statement_timestamp())),
  'fileBytes',coalesce(t.file_bytes,0),'databaseBytes',coalesce(t.database_bytes,0),
  'revision',coalesce(s.revision,0),'priority',coalesce(s.priority,'{}'::uuid[]),
  'staffOrder',ARRAY(SELECT m.principal_id FROM tw_identity.memberships m WHERE m.org_id=o.id AND m.status='active' AND m.principal_id<>o.owner_id ORDER BY m.joined_at,m.id))
 WHEN t.ends_at IS NOT NULL AND tw_billing_private.access_v1(o.id,p_actor)='active'
 THEN jsonb_build_object('fileBytes',t.file_bytes,'databaseBytes',t.database_bytes)
 ELSE '{}'::jsonb END
 FROM tw_identity.organizations o LEFT JOIN tw_billing_private.annual_term_v1(o.id) t ON true
 LEFT JOIN tw_billing_private.seat_preferences_v1 s ON s.org_id=o.id WHERE o.id=p_org
$function$
;
