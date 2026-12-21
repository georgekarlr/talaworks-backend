-- Review only. Requires independent-storage, pending-annual-plan and annual-owner-command.
-- No checkout grant, schedule or provider configuration is enabled by this migration.
BEGIN;
SET LOCAL lock_timeout='3s';
ALTER TABLE tw_billing_private.annual_reviews_v1
 ADD COLUMN storage_revision integer NOT NULL DEFAULT 1 CHECK(storage_revision BETWEEN 1 AND 2147483646);
ALTER TABLE tw_billing_private.annual_checkout_claims_v1
 ADD COLUMN storage_id uuid, ADD COLUMN storage_kind text, ADD COLUMN storage_units integer,
 ADD COLUMN storage_renewal boolean,
 ADD CONSTRAINT annual_storage_selection CHECK (
  (storage_id IS NULL AND storage_kind IS NULL AND storage_units IS NULL AND storage_renewal IS NULL)
  OR (storage_id IS NOT NULL AND storage_kind IS NOT NULL AND storage_units IS NOT NULL AND storage_renewal IS NOT NULL
    AND storage_kind IN ('database','files') AND storage_units BETWEEN 1 AND CASE WHEN storage_kind='database' THEN 100000 ELSE 1000 END));

-- Keep base receipts and the editable plan independent of storage orders.
CREATE FUNCTION tw_identity.storage_payment_status_v1(p_org uuid)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' SET timezone='UTC' AS $status$
DECLARE
 status jsonb; owner_id_now uuid:=tw_identity.actor(); pending record; history jsonb;
 capacity record; rates tw_billing_private.annual_php_prices_v1%rowtype; rev integer;
BEGIN
 -- Authenticates the current owner before any extension or receipt lookup.
 status:=tw_identity.annual_payment_status_v1(p_org);
 SELECT storage_kind,storage_units,storage_renewal INTO pending
  FROM tw_billing_private.annual_checkout_claims_v1
  WHERE org_id=p_org AND owner_id=owner_id_now AND NOT settled AND storage_id IS NOT NULL;
 IF FOUND THEN
  status:=jsonb_set(status,'{pending}',((status->'pending')-'plan')||jsonb_build_object('storage',
    jsonb_build_object('kind',pending.storage_kind,'units',pending.storage_units,'renewal',pending.storage_renewal,
     'baseActive',EXISTS(SELECT 1 FROM tw_billing_private.annual_coverage_v2(p_org,statement_timestamp())))));
 END IF;
 SELECT jsonb_agg(r.item ORDER BY r.paid DESC,r.ends DESC,r.id DESC) INTO history FROM (
  SELECT t.invoice_id AS id,p.paid_at AS paid,t.ends_at AS ends,
   jsonb_build_object('invoiceId',t.invoice_id,'extensionId',t.extension_id,'kind',t.kind,'units',t.units,
    'paidAt',p.paid_at,'startsAt',t.starts_at,'endsAt',t.ends_at,'amount',p.paid_minor) AS item
  FROM tw_billing_private.storage_terms_v1 t
  JOIN tw_billing_private.organization_invoices i ON i.invoice_id=t.invoice_id AND i.org_id=t.org_id
  JOIN tw_billing_private.organization_payment_receipts p ON p.invoice_id=t.invoice_id
   AND p.currency='PHP' AND p.paid_minor=i.payable_minor AND p.merchant_reference=i.merchant_reference
  WHERE t.org_id=p_org AND i.payer_id=owner_id_now
  ORDER BY p.paid_at DESC,t.ends_at DESC,t.invoice_id DESC LIMIT 12
 ) r;
 IF history IS NOT NULL THEN status:=status||jsonb_build_object('storageReceipts',history); END IF;
 SELECT * INTO capacity FROM tw_billing_private.storage_capacity_v1(p_org,statement_timestamp());
 IF NOT FOUND OR status->'pending'<>'null'::jsonb OR status#>>'{receipts,0,invoiceId}' IS NULL THEN RETURN status; END IF;
 SELECT * INTO rates FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1;
 SELECT storage_revision INTO rev FROM tw_billing_private.annual_reviews_v1
  WHERE org_id=p_org AND owner_id=owner_id_now;
 IF rev IS NULL OR rev>=2147483646 OR rates.version IS NULL THEN RETURN status; END IF;
 RETURN status||jsonb_build_object('storageOffer',jsonb_build_object('revision',rev,'version',rates.version,
   'database',rates.database_minor,'files',rates.file_minor,'remainingDatabase',100000-capacity.extra_db,
   'remainingFiles',1000-capacity.extra_tb));
END $status$;
REVOKE ALL ON FUNCTION tw_identity.storage_payment_status_v1(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION tw_identity.storage_payment_status_v1(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.tw_c2_annual_payment_status(p_org uuid)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_identity.storage_payment_status_v1(p_org)
$rpc$;

-- Verify a separately gated signed command. The only browser-selected
-- identifier is an existing extension to renew. New IDs are server-issued.
CREATE FUNCTION tw_annual_monitoring.storage_claim_v1(envelope text,mac text)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC' AS $claim$
DECLARE
 k bytea; body jsonb; org uuid; actor uuid; invoice uuid; extension uuid; renewal boolean;
 category text; qty integer; rate bigint; rev integer; prices tw_billing_private.annual_php_prices_v1%rowtype;
 prior tw_billing_private.storage_terms_v1%rowtype; base record; used bigint; latest uuid;
 c tw_billing_private.annual_checkout_claims_v1%rowtype;
BEGIN
 IF session_user<>'tw_annual_monitor' OR current_user<>'postgres'
    OR (octet_length(envelope) BETWEEN 80 AND 1024) IS NOT TRUE
    OR (mac ~ '^[0-9a-f]{64}$') IS NOT TRUE
 THEN RAISE EXCEPTION 'Restricted storage claim' USING errcode='42501'; END IF;
 SELECT secret INTO STRICT k FROM tw_annual_monitoring.verifier_v1 WHERE singleton;
 IF extensions.digest(extensions.hmac(convert_to('tw-owner-v1:'||envelope,'UTF8'),k,'sha256'),'sha256')
   IS DISTINCT FROM extensions.digest(decode(mac,'hex'),'sha256')
 THEN RAISE EXCEPTION 'Unauthorized storage claim' USING errcode='42501'; END IF;
 body:=envelope::jsonb;
 org:=(body->>'organizationId')::uuid; actor:=(body->>'principalId')::uuid; invoice:=(body->>'invoice')::uuid;
 extension:=(body#>>'{storage,extensionId}')::uuid; renewal:=extension IS NOT NULL;
 category:=body#>>'{storage,kind}'; qty:=(body#>>'{storage,units}')::integer;
 IF body->>'type' IS DISTINCT FROM 'talaworks.annual.owner.v1' OR body->>'action' IS DISTINCT FROM 'storage'
    OR invoice IS NULL OR (body->'storage' ? 'extensionId') IS NOT TRUE
    OR (category IN ('database','files')) IS NOT TRUE
    OR (qty BETWEEN 1 AND CASE WHEN category='database' THEN 100000 ELSE 1000 END) IS NOT TRUE
    OR (to_timestamp((body->>'issued')::bigint) BETWEEN clock_timestamp()-interval '60 seconds'
        AND clock_timestamp()+interval '10 seconds') IS NOT TRUE
 THEN RAISE EXCEPTION 'Invalid storage claim' USING errcode='22023'; END IF;
 LOCK TABLE tw_billing_private.annual_php_prices_v1 IN SHARE MODE;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id
  WHERE o.id=org AND o.owner_id=actor AND o.status='active' AND m.status='active' FOR UPDATE OF o,m;
 IF NOT FOUND OR NOT EXISTS(SELECT FROM tw_identity.organization_database_quota_v1 WHERE org_id=org)
 THEN RAISE EXCEPTION 'Active owner required' USING errcode='42501'; END IF;
 SELECT * INTO STRICT base FROM tw_billing_private.annual_coverage_v2(org,clock_timestamp());
 SELECT * INTO STRICT prices FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1;
 SELECT storage_revision INTO STRICT rev FROM tw_billing_private.annual_reviews_v1
  WHERE org_id=org AND owner_id=actor FOR UPDATE;
 SELECT i.invoice_id INTO latest FROM tw_billing_private.organization_invoices i
  JOIN tw_billing_private.organization_payment_receipts p ON p.invoice_id=i.invoice_id
  WHERE i.org_id=org AND i.payer_id=actor AND i.interval_months=12 AND i.approved_quote_reference NOT LIKE 'storage-v1:%'
  ORDER BY p.paid_at DESC,i.period_end DESC,i.invoice_id DESC LIMIT 1;
 rate:=CASE WHEN category='database' THEN prices.database_minor ELSE prices.file_minor END;
 IF latest IS NULL OR latest IS DISTINCT FROM (body->>'lastInvoice')::uuid
    OR prices.version IS DISTINCT FROM (body->>'version')::integer OR rev IS DISTINCT FROM (body->>'revision')::integer
    OR rev>=2147483646 OR rate::numeric*qty NOT BETWEEN 100 AND 9007199254740991
    OR rate::numeric*qty IS DISTINCT FROM (body->>'amount')::numeric
    OR EXISTS(SELECT FROM tw_billing_private.organization_invoices WHERE invoice_id=invoice)
 THEN RAISE EXCEPTION 'Storage quote changed' USING errcode='40001'; END IF;
 IF renewal THEN
  SELECT * INTO STRICT prior FROM tw_billing_private.storage_terms_v1
   WHERE org_id=org AND extension_id=extension ORDER BY ends_at DESC LIMIT 1;
  IF (prior.kind,prior.units) IS DISTINCT FROM (category,qty) OR prior.ends_at<=clock_timestamp()
  THEN RAISE EXCEPTION 'Storage renewal changed' USING errcode='40001'; END IF;
 ELSE
  extension:=gen_random_uuid();
 END IF;
 SELECT coalesce(sum(q.units),0) INTO used FROM (
   SELECT max(t.units) units FROM tw_billing_private.storage_terms_v1 t
    WHERE t.org_id=org AND t.kind=category AND t.extension_id<>extension
     AND t.ends_at>clock_timestamp() GROUP BY t.extension_id
 ) q;
 IF used+qty>(CASE WHEN category='database' THEN 100000-base.extra_db ELSE 1000-base.extra_tb END)
 THEN RAISE EXCEPTION 'Storage exceeds allowance' USING errcode='22023'; END IF;
 -- The same unique open-order index excludes a competing base checkout.
 -- Retain base quantities for the existing owner resume validation.
 INSERT INTO tw_billing_private.annual_checkout_claims_v1(invoice_id,org_id,owner_id,revision,price_version,
   staff,extra_db,extra_tb,amount,merchant,storage_id,storage_kind,storage_units,storage_renewal)
 VALUES(invoice,org,actor,rev,prices.version,base.staff_seats,base.extra_db,base.extra_tb,
   rate*qty,'talaworks-annual-v1',extension,category,qty,renewal) RETURNING * INTO c;
 UPDATE tw_billing_private.annual_reviews_v1 SET storage_revision=rev+1 WHERE org_id=org;
 RETURN jsonb_build_object('invoiceId',c.invoice_id,'claimId',c.claim_id,'merchantReference',c.merchant,
   'payableMinor',c.amount,'currency','PHP','storageKind',category,'storageUnits',qty);
END $claim$;
REVOKE ALL ON FUNCTION tw_annual_monitoring.storage_claim_v1(text,text)
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;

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
  IF c.storage_id IS NOT NULL THEN
   -- The extension ledger owns its actual coverage interval. Early renewals
   -- start at the previous end, never at a second overlapping payment.
   SELECT greatest(p_paid_at,max(ends_at)) INTO starts FROM tw_billing_private.storage_terms_v1
    WHERE org_id=oid AND extension_id=c.storage_id;
   INSERT INTO tw_billing_private.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,
    additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,payable_currency,payable_minor,
    approved_quote_reference,merchant_reference,created_at)
   VALUES(c.invoice_id,oid,c.owner_id,c.claim_id,1,
    CASE WHEN c.storage_kind='database' THEN c.storage_units ELSE 0 END,
    CASE WHEN c.storage_kind='files' THEN c.storage_units ELSE 0 END,starts,starts+interval '12 months',12,'PHP',c.amount,
    'storage-v1:'||c.price_version||':'||c.storage_id,c.merchant,date_trunc('second',c.started));
  ELSE
  starts:=tw_billing_private.next_annual_start_v2(oid,p_paid_at,c.staff,c.extra_db,c.extra_tb);
  ends:=starts+interval '12 months';
  INSERT INTO tw_billing_private.organization_invoices(invoice_id,org_id,payer_id,request_key,billable_members,
   additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,payable_currency,payable_minor,
   approved_quote_reference,merchant_reference,created_at)
  VALUES(c.invoice_id,oid,c.owner_id,c.claim_id,1+c.staff,c.extra_db,c.extra_tb,starts,ends,12,'PHP',c.amount,
   'annual-php:'||c.price_version||':'||c.revision||':'||c.claim_id,c.merchant,date_trunc('second',c.started));
  END IF;
  PERFORM tw_billing_private.bind_approved_checkout(c.invoice_id,c.merchant,c.checkout_id);
 END IF;
 result:=tw_billing_private.apply_confirmed_payment_v4(p_invoice,p_merchant,p_payment,p_checkout,p_event,p_amount,p_currency,p_paid_at);
 IF result IS DISTINCT FROM c.invoice_id THEN RAISE EXCEPTION 'Unconfirmed payment';END IF;
 IF NOT c.settled THEN UPDATE tw_billing_private.annual_checkout_claims_v1 SET settled=true WHERE invoice_id=p_invoice; END IF;
 RETURN result;
END $function$
;

COMMIT;
