-- TalaWorks only. Store a one-way verifier, never a PayMongo or Worker secret.
SET LOCAL lock_timeout='4s';
CREATE SCHEMA tw_collection;
REVOKE ALL ON SCHEMA tw_collection FROM PUBLIC,anon,authenticated;
CREATE TABLE tw_collection.verifier (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 fingerprint bytea NOT NULL CHECK(octet_length(fingerprint)=32)
);
CREATE TABLE tw_collection.quotes (
 id uuid PRIMARY KEY, intent text UNIQUE NOT NULL CHECK(intent ~ '^pi_[A-Za-z0-9_-]{5,150}$'),
 ref text NOT NULL CHECK(ref ~ '^[a-f0-9]{64}$'),
 org uuid NOT NULL REFERENCES tw_identity.organizations(id),
 owner_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 revision integer NOT NULL, version integer NOT NULL, staff integer NOT NULL, db integer NOT NULL, tb integer NOT NULL,
 amount bigint NOT NULL CHECK(amount>=100), expires timestamptz NOT NULL, created timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(id,intent,amount)
);
CREATE INDEX ON tw_collection.quotes(org,expires);
CREATE INDEX ON tw_collection.quotes(owner_id);
REVOKE ALL ON ALL TABLES IN SCHEMA tw_collection FROM PUBLIC,anon,authenticated;
ALTER TABLE tw_collection.verifier ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_collection.quotes ENABLE ROW LEVEL SECURITY;

-- Preserve the retired checkout path's lock. Only a pre-bound Ceintelly intent can settle.
ALTER TABLE tw_billing_private.organization_checkout_binding
 DROP CONSTRAINT organization_checkout_binding_checkout_id_check,
 ADD CONSTRAINT ceintelly_checkout_id CHECK (checkout_id ~ '^cs_[A-Za-z0-9_-]{1,150}$'
 OR (merchant_reference='ceintelly-qrph-live' AND checkout_id ~ '^pi_[A-Za-z0-9_-]{5,150}$'));
ALTER TABLE tw_billing_private.organization_payment_receipts
 DROP CONSTRAINT manual_only_no_online_receipts,
 ADD CONSTRAINT ceintelly_only CHECK(provider='paymongo' AND merchant_reference='ceintelly-qrph-live'
 AND provider_payment_id ~ '^pay_[A-Za-z0-9_-]{5,150}$'
 AND provider_event_id ~ '^(evt_[A-Za-z0-9_-]+|readback:pay_[A-Za-z0-9_-]+)$'),
 ADD CONSTRAINT ceintelly_bound_receipt FOREIGN KEY(invoice_id,provider_checkout_id,paid_minor)
 REFERENCES tw_collection.quotes(id,intent,amount);

CREATE FUNCTION tw_collection.process(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC' AS $$
DECLARE
 token text:=current_setting('request.headers',true)::jsonb->>'x-tw-collection';
 item tw_collection.quotes%rowtype; receipt tw_billing_private.organization_payment_receipts%rowtype;
 r tw_billing_private.annual_reviews_v1%rowtype; rates tw_billing_private.annual_php_prices_v1%rowtype;
 quota tw_identity.organization_database_quota_v1%rowtype;
 org_id_arg uuid; purchaser uuid; at_time timestamptz; paid timestamptz; total numeric;
 merchant constant text:='ceintelly-qrph-live';
BEGIN
 IF token IS NULL OR length(token)<>64 OR NOT EXISTS(SELECT FROM tw_collection.verifier
   WHERE fingerprint=sha256(convert_to(token,'UTF8')))
 THEN RAISE EXCEPTION 'Collection authentication required' USING errcode='42501'; END IF;
 IF p->>'action'='probe' THEN RETURN jsonb_build_object('ready',true); END IF;
 IF p->>'action'='bind' THEN
   org_id_arg:=(p->>'org')::uuid; purchaser:=(p->>'owner')::uuid;
 ELSIF p->>'action'='settle' THEN
   SELECT * INTO STRICT item FROM tw_collection.quotes WHERE id=(p->>'id')::uuid FOR UPDATE;
   IF (item.intent,item.ref,item.amount,jsonb_build_array(item.staff,item.db,item.tb))
     IS DISTINCT FROM (p->>'intent',p->>'ref',(p->>'amount')::bigint,p->'plan')
   THEN RAISE EXCEPTION 'Order mismatch'; END IF;
   paid:=to_timestamp((p->>'paidAt')::bigint);
   IF paid IS NULL OR paid<item.created-interval '60 seconds' OR paid>item.expires+interval '60 seconds'
     OR paid>clock_timestamp()+interval '60 seconds' THEN RAISE EXCEPTION 'Payment time mismatch'; END IF;
   SELECT * INTO receipt FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=item.id;
   IF FOUND THEN
     IF (receipt.provider_payment_id,receipt.paid_at) IS DISTINCT FROM (p->>'payment',paid)
       THEN RAISE EXCEPTION 'Receipt mismatch'; END IF;
     RETURN jsonb_build_object('applied',item.id,'payment',receipt.provider_payment_id);
   END IF;
   org_id_arg:=item.org; purchaser:=item.owner_id;
 ELSE RAISE EXCEPTION 'Invalid action'; END IF;

 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m
   ON m.org_id=o.id AND m.principal_id=o.owner_id AND m.status='active'
   WHERE o.id=org_id_arg AND o.status='active' AND o.owner_id=purchaser FOR UPDATE OF o,m;
 IF NOT FOUND THEN RAISE EXCEPTION 'Organization unavailable'; END IF;
 SELECT * INTO STRICT quota FROM tw_identity.organization_database_quota_v1 WHERE org_id=org_id_arg FOR UPDATE;
 at_time:=clock_timestamp();
 IF tw_billing_private.subscription_target_v1(org_id_arg,at_time)->>'state' IS DISTINCT FROM 'available'
 THEN RAISE EXCEPTION 'Subscription conflict'; END IF;

 IF p->>'action'='bind' THEN
   SELECT * INTO STRICT r FROM tw_billing_private.annual_reviews_v1
     WHERE org_id=org_id_arg AND owner_id=purchaser FOR SHARE;
   SELECT * INTO STRICT rates FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1;
   total:=rates.base_minor::numeric+rates.seat_minor::numeric*r.staff+
          rates.database_minor::numeric*r.extra_db+rates.file_minor::numeric*r.extra_tb;
   IF (r.revision,r.price_version,r.price_version,total,jsonb_build_array(r.staff,r.extra_db,r.extra_tb))
     IS DISTINCT FROM ((p->>'revision')::integer,(p->>'version')::integer,rates.version,(p->>'amount')::numeric,p->'plan')
   THEN RAISE EXCEPTION 'Stale quote'; END IF;
   INSERT INTO tw_collection.quotes(id,intent,ref,org,owner_id,revision,version,staff,db,tb,amount,expires)
   VALUES((p->>'id')::uuid,p->>'intent',p->>'ref',org_id_arg,purchaser,r.revision,r.price_version,
          r.staff,r.extra_db,r.extra_tb,total,to_timestamp((p->>'expires')::bigint))
   ON CONFLICT(id) DO NOTHING;
   SELECT * INTO STRICT item FROM tw_collection.quotes WHERE id=(p->>'id')::uuid;
   IF (item.org,item.owner_id,item.ref,item.intent,item.revision,item.version,item.amount,item.staff,item.db,item.tb)
      IS DISTINCT FROM (org_id_arg,purchaser,p->>'ref',p->>'intent',r.revision,r.price_version,total::bigint,r.staff,r.extra_db,r.extra_tb)
      OR item.expires<=at_time OR item.expires>at_time+interval '31 minutes'
   THEN RAISE EXCEPTION 'Quote conflict'; END IF;
 END IF;
 IF (quota.enforcement_enabled AND quota.additional_gb IS DISTINCT FROM item.db)
   OR quota.used_bytes+quota.reserved_bytes>(1::bigint+item.db)*1000000000
   OR (SELECT coalesce(sum(quota_bytes),0) FROM tw_identity.attachment_destinations
     WHERE org_id=item.org AND mode='talaworks_managed')>1000000000::bigint+item.tb::bigint*1000000000000
 THEN RAISE EXCEPTION 'Capacity conflict'; END IF;
 IF p->>'action'='bind' THEN RETURN jsonb_build_object('bound',item.id); END IF;

 INSERT INTO tw_billing_private.organization_invoices(invoice_id,org_id,payer_id,request_key,
   billable_members,additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,
   payable_currency,payable_minor,approved_quote_reference,merchant_reference)
 VALUES(item.id,item.org,item.owner_id,item.id,item.staff+1,item.db,item.tb,at_time,at_time+interval '12 months',
   12,'PHP',item.amount,'ceintelly:'||item.ref,merchant);
 INSERT INTO tw_billing_private.organization_checkout_binding(invoice_id,merchant_reference,checkout_id,checkout_reference)
 VALUES(item.id,merchant,item.intent,'tw-'||item.id);
 INSERT INTO tw_billing_private.organization_payment_receipts(invoice_id,provider,merchant_reference,provider_payment_id,
   provider_checkout_id,provider_event_id,paid_minor,currency,paid_at)
 VALUES(item.id,'paymongo',merchant,p->>'payment',item.intent,coalesce(p->>'event','readback:'||(p->>'payment')),item.amount,'PHP',paid);
 INSERT INTO tw_billing_private.organization_entitlement(org_id,invoice_id) VALUES(item.org,item.id)
 ON CONFLICT(org_id) DO UPDATE SET invoice_id=excluded.invoice_id;
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=item.db
 WHERE org_id=item.org AND additional_gb IS DISTINCT FROM item.db;
 IF NOT EXISTS (SELECT FROM tw_billing_private.annual_coverage_v2(item.org,clock_timestamp()) a
   WHERE a.invoice_id=item.id AND a.staff_seats=item.staff AND a.extra_db=item.db AND a.extra_tb=item.tb)
 THEN RAISE EXCEPTION 'Coverage not confirmed'; END IF;
 RETURN jsonb_build_object('applied',item.id,'payment',p->>'payment');
END $$;
REVOKE ALL ON FUNCTION tw_collection.process(jsonb) FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA tw_collection TO anon;
GRANT EXECUTE ON FUNCTION tw_collection.process(jsonb) TO anon;
CREATE FUNCTION public.tw_ceintelly_v1(p jsonb) RETURNS jsonb LANGUAGE sql SECURITY INVOKER
 SET search_path='' AS $$ SELECT tw_collection.process(p) $$;
REVOKE ALL ON FUNCTION public.tw_ceintelly_v1(jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.tw_ceintelly_v1(jsonb) TO anon;
NOTIFY pgrst,'reload schema';
