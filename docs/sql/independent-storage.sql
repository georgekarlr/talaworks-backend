-- Independent, prepaid storage terms. The original package stays intact.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

CREATE TABLE tw_billing_private.storage_terms_v1(
 invoice_id uuid PRIMARY KEY REFERENCES tw_billing_private.organization_payment_receipts(invoice_id),
 org_id uuid NOT NULL, extension_id uuid NOT NULL,
 kind text NOT NULL CHECK(kind IN ('database','files')),
 units integer NOT NULL CHECK(units BETWEEN 1 AND CASE WHEN kind='database' THEN 100000 ELSE 1000 END),
 starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL CHECK(ends_at>starts_at),
 FOREIGN KEY(invoice_id,org_id) REFERENCES tw_billing_private.organization_invoices(invoice_id,org_id),
 UNIQUE(org_id,extension_id,starts_at)
);
CREATE INDEX storage_active_v1 ON tw_billing_private.storage_terms_v1(org_id,ends_at);
ALTER TABLE tw_billing_private.storage_terms_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.storage_terms_v1 FROM PUBLIC,anon,authenticated,service_role;
CREATE POLICY storage_server_only ON tw_billing_private.storage_terms_v1 FOR ALL TO PUBLIC USING(false) WITH CHECK(false);
CREATE TRIGGER immutable_storage_terms BEFORE UPDATE OR DELETE ON tw_billing_private.storage_terms_v1
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();

-- One serialized operation after the existing validation of merchant, amount,
-- checkout binding and receipt identity. A storage receipt never buys seats.
CREATE FUNCTION tw_billing_private.credit_storage_v1(p_invoice uuid)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $credit$
DECLARE i tw_billing_private.organization_invoices%rowtype; paid timestamptz; ext uuid; category text;
 qty integer; rate bigint; previous tw_billing_private.storage_terms_v1%rowtype;
 starts timestamptz; ends timestamptz; current_base record; in_use bigint;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'Private storage operation' USING errcode='42501'; END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id
   WHERE o.id=i.org_id AND o.owner_id=i.payer_id AND o.status='active' AND m.status='active' FOR UPDATE OF o,m;
 IF NOT FOUND THEN RAISE EXCEPTION 'Current owner required' USING errcode='42501'; END IF;
 SELECT r.paid_at INTO STRICT paid FROM tw_billing_private.organization_payment_receipts r
 JOIN tw_billing_private.organization_checkout_binding b ON b.invoice_id=r.invoice_id
  AND b.checkout_id=r.provider_checkout_id AND b.merchant_reference=r.merchant_reference
 WHERE r.invoice_id=i.invoice_id AND r.currency='PHP' AND r.merchant_reference=i.merchant_reference
  AND r.paid_minor=i.payable_minor AND r.paid_at>=i.created_at AND r.paid_at<=clock_timestamp();
 IF EXISTS(SELECT 1 FROM tw_billing_private.storage_terms_v1 WHERE invoice_id=p_invoice) THEN RETURN;END IF;
 IF i.approved_quote_reference!~'^storage-v1:[1-9][0-9]{0,9}:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR i.interval_months<>12 OR i.billable_members<>1 OR (i.additional_database_gb>0)=(i.managed_storage_tb>0)
 THEN RAISE EXCEPTION 'One annual storage kind required' USING errcode='22023'; END IF;
 ext:=split_part(i.approved_quote_reference,':',3)::uuid;
 category:=CASE WHEN i.additional_database_gb>0 THEN 'database' ELSE 'files' END;
 qty:=i.additional_database_gb+i.managed_storage_tb;
 SELECT CASE WHEN category='database' THEN database_minor ELSE file_minor END INTO STRICT rate
 FROM tw_billing_private.annual_php_prices_v1 WHERE version=split_part(i.approved_quote_reference,':',2)::integer;
 IF rate::numeric*qty<>i.payable_minor THEN RAISE EXCEPTION 'Storage price mismatch' USING errcode='22023'; END IF;
 SELECT * INTO current_base FROM tw_billing_private.annual_coverage_v2(i.org_id,clock_timestamp());
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM tw_billing_private.annual_coverage_v2(i.org_id,paid))
 THEN RAISE EXCEPTION 'Active organization required' USING errcode='42501';END IF;
 SELECT * INTO previous FROM tw_billing_private.storage_terms_v1
 WHERE org_id=i.org_id AND extension_id=ext ORDER BY ends_at DESC LIMIT 1;
 IF FOUND AND (previous.kind,previous.units) IS DISTINCT FROM (category,qty)
 THEN RAISE EXCEPTION 'Extension mismatch' USING errcode='40001';END IF;
 starts:=greatest(paid,previous.ends_at); ends:=starts+interval '12 months';
 IF ends<=clock_timestamp() THEN RAISE EXCEPTION 'Lapsed storage term' USING errcode='40001';END IF;
 -- A new allocation starts immediately. Renewing the same quantity only extends
 -- its own end. Count each overlapping allocation once against the UI bounds.
 SELECT coalesce(sum(q.units),0) INTO in_use FROM (
   SELECT max(t.units) units FROM tw_billing_private.storage_terms_v1 t
   WHERE t.org_id=i.org_id AND t.kind=category AND t.extension_id<>ext
     AND t.starts_at<ends AND t.ends_at>starts GROUP BY t.extension_id
 ) q;
 IF (category='files' AND in_use+qty+current_base.extra_tb>1000)
 OR (category='database' AND in_use+qty+current_base.extra_db>100000)
 THEN RAISE EXCEPTION 'Storage quantity too large' USING errcode='22023';END IF;
 INSERT INTO tw_billing_private.storage_terms_v1(invoice_id,org_id,extension_id,kind,units,starts_at,ends_at)
 VALUES(p_invoice,i.org_id,ext,category,qty,starts,ends);
END $credit$;

-- Include storage only while the base is active. Terms run on the clock
-- even if the base has lapsed. Each interval is [start, end).
CREATE FUNCTION tw_billing_private.storage_capacity_v1(p_org uuid,p_at timestamptz)
RETURNS TABLE(ends_at timestamptz,staff_seats integer,base_db integer,extra_db integer,extra_tb integer)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $capacity$
 SELECT a.ends_at,a.staff_seats,a.extra_db,
   (a.extra_db+coalesce(sum(t.units) FILTER(WHERE t.kind='database'),0))::integer,
   (a.extra_tb+coalesce(sum(t.units) FILTER(WHERE t.kind='files'),0))::integer
 FROM tw_billing_private.annual_coverage_v2(p_org,p_at) a
 LEFT JOIN tw_billing_private.storage_terms_v1 t ON t.org_id=p_org AND t.starts_at<=p_at AND p_at<t.ends_at
 GROUP BY a.ends_at,a.staff_seats,a.extra_db,a.extra_tb
$capacity$;

CREATE FUNCTION tw_billing_private.storage_schedule_v1(p_org uuid,p_at timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $schedule$
 WITH periods AS (
  SELECT extension_id,kind,units,max(ends_at) AS deadline
  FROM tw_billing_private.storage_terms_v1 WHERE org_id=p_org GROUP BY extension_id,kind,units
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('extensionId',extension_id,'kind',kind,'units',units,
  'endsAt',deadline) ORDER BY deadline,extension_id),'[]'::jsonb)
 FROM periods WHERE deadline+interval '3 months'>p_at
$schedule$;

REVOKE ALL ON FUNCTION tw_billing_private.credit_storage_v1(uuid),
 tw_billing_private.storage_capacity_v1(uuid,timestamptz),
 tw_billing_private.storage_schedule_v1(uuid,timestamptz) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION tw_billing_private.annual_coverage_v2(p_org uuid, p_at timestamp with time zone)
 RETURNS TABLE(invoice_id uuid, starts_at timestamp with time zone, ends_at timestamp with time zone, staff_seats integer, extra_db integer, extra_tb integer)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
 WITH RECURSIVE paid AS MATERIALIZED (
  SELECT i.invoice_id,i.period_start,i.period_end,i.billable_members-1 AS seats,
   i.additional_database_gb AS db,i.managed_storage_tb AS tb
  FROM tw_billing_private.organization_invoices i
  JOIN tw_billing_private.organization_payment_receipts r ON i.invoice_id=r.invoice_id
   AND i.merchant_reference=r.merchant_reference AND i.payable_minor=r.paid_minor AND i.payable_currency=r.currency
  JOIN tw_billing_private.organization_checkout_binding c ON c.invoice_id=i.invoice_id
   AND c.merchant_reference=i.merchant_reference AND c.checkout_id=r.provider_checkout_id
  WHERE i.org_id=p_org AND i.approved_quote_reference NOT LIKE 'storage-v1:%' AND i.interval_months=12 AND i.period_end=i.period_start+interval '12 months'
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
$function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.next_annual_start_v2(p_org uuid, p_at timestamp with time zone, p_staff integer, p_db integer, p_tb integer)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE term record; starts timestamptz:=p_at;
BEGIN
 SELECT * INTO term FROM tw_billing_private.annual_coverage_v2(p_org,p_at);
 IF FOUND THEN
  IF (term.staff_seats,term.extra_db,term.extra_tb) IS DISTINCT FROM (p_staff,p_db,p_tb)
  THEN RAISE EXCEPTION 'Renew the current package separately from capacity changes' USING errcode='40001'; END IF;
  starts:=term.ends_at;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices i WHERE i.org_id=p_org AND i.approved_quote_reference NOT LIKE 'storage-v1:%' AND i.period_end>starts)
 THEN RAISE EXCEPTION 'An existing invoice needs review' USING errcode='40001'; END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.storage_terms_v1 st WHERE st.org_id=p_org AND st.ends_at>starts
    AND st.starts_at<=starts GROUP BY st.kind HAVING sum(st.units)>CASE WHEN st.kind='database' THEN 100000-p_db ELSE 1000-p_tb END)
 THEN RAISE EXCEPTION 'Combined storage outside supported range' USING errcode='22023'; END IF;
 RETURN starts;
END $function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.access_v1(p_org uuid, p_actor uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT CASE WHEN a.ends_at IS NULL THEN
  CASE WHEN EXISTS (SELECT 1 FROM tw_billing_private.organization_payment_receipts r JOIN tw_billing_private.organization_invoices i USING(invoice_id)
   WHERE i.org_id=o.id AND i.approved_quote_reference NOT LIKE 'storage-v1:%' AND i.period_end<=statement_timestamp()) THEN 'expired' ELSE 'unsubscribed' END
 WHEN o.owner_id=p_actor OR EXISTS (SELECT 1 FROM tw_billing_private.roster_v1(o.id) s WHERE s.principal=p_actor AND s.position_no<=a.staff_seats)
 THEN 'active' ELSE 'seat_required' END
 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id
 LEFT JOIN tw_billing_private.annual_term_v1(o.id) a ON true
 WHERE o.id=p_org AND o.status='active' AND m.status='active' AND m.principal_id=p_actor
$function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.annual_term_v1(p_org uuid)
 RETURNS TABLE(ends_at timestamp with time zone, staff_seats integer, file_bytes bigint, database_bytes bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT a.ends_at,a.staff_seats,1000000000::bigint+a.extra_tb::bigint*1000000000000,
  (1::bigint+a.extra_db)*1000000000
 FROM tw_billing_private.storage_capacity_v1(p_org,statement_timestamp()) a
$function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.paid_managed_bytes_v3(p_org uuid, p_additional integer)
 RETURNS bigint
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT 1000000000::bigint+a.extra_tb::bigint*1000000000000
 FROM tw_billing_private.storage_capacity_v1(p_org,clock_timestamp()) a WHERE a.base_db=p_additional
$function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.current_organization_entitlement(p_org uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object(
  'organizationId',i.org_id,'invoiceId',i.invoice_id,'periodStart',i.period_start,'periodEnd',coalesce(a.ends_at,i.period_end),
  'active',a.invoice_id IS NOT NULL,
  'additionalDatabaseGb',coalesce(s.extra_db,0),
  'databaseLimitBytes',(1::bigint+coalesce(s.extra_db,0))*1000000000::bigint,
  'managedStorageTb',coalesce(s.extra_tb,0),
  'managedStorageLimitBytes',1000000000::bigint+coalesce(s.extra_tb,0)::bigint*1000000000000::bigint
 )
 FROM tw_billing_private.organization_entitlement e
 LEFT JOIN tw_billing_private.annual_coverage_v2(p_org,statement_timestamp()) a ON true
 LEFT JOIN tw_billing_private.storage_capacity_v1(p_org,statement_timestamp()) s ON true
 JOIN tw_billing_private.organization_invoices i ON i.org_id=e.org_id AND i.invoice_id=coalesce(a.invoice_id,e.invoice_id)
 JOIN tw_billing_private.organization_payment_receipts r ON r.invoice_id=i.invoice_id
 WHERE e.org_id=p_org
$function$
;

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
  WHERE i.org_id=p_org AND i.payer_id=who AND i.approved_quote_reference NOT LIKE 'storage-v1:%' AND i.interval_months=12 AND r.currency='PHP'
  ORDER BY r.paid_at DESC LIMIT 12) q;
 extensions:=tw_billing_private.storage_schedule_v1(p_org,statement_timestamp());
 RETURN jsonb_build_object('organizationId',p_org,'currency','PHP','pending',pending,'receipts',history)||
 CASE WHEN jsonb_array_length(extensions)>0 THEN jsonb_build_object('storageExtensions',extensions) ELSE '{}'::jsonb END;
END $function$
;

CREATE OR REPLACE FUNCTION tw_identity.organization_database_capacity_v1(p_org uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a uuid:=tw_identity.actor();result jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=p_org AND o.owner_id=a AND o.status='active' AND m.status='active') THEN RAISE EXCEPTION 'Access denied' USING errcode='42501';END IF;
 WITH effective AS (
  SELECT q.org_id,q.used_bytes,q.reserved_bytes,q.enforcement_enabled,
   CASE WHEN a.extra_db IS NOT NULL THEN a.extra_db ELSE q.additional_gb END AS additional_gb,
   CASE WHEN a.extra_db IS NOT NULL THEN (1::bigint+a.extra_db)*1000000000 ELSE q.limit_bytes END AS limit_bytes
  FROM tw_identity.organization_database_quota_v1 q LEFT JOIN tw_billing_private.storage_capacity_v1(p_org,statement_timestamp()) a ON true
  WHERE q.org_id=p_org
 )
 SELECT jsonb_build_object('organizationId',q.org_id,'measurementVersion','logical-json-v1','includedGb',CASE WHEN q.additional_gb IS NOT NULL THEN 1 ELSE NULL END,'additionalGb',q.additional_gb,'extensionMonthlyCents',q.additional_gb::bigint*100,'limitBytes',q.limit_bytes,'usedBytes',q.used_bytes,'reservedBytes',q.reserved_bytes,'availableBytes',CASE WHEN q.limit_bytes IS NULL THEN NULL ELSE greatest(0,q.limit_bytes-q.used_bytes-q.reserved_bytes) END,'enforcementEnabled',q.enforcement_enabled)
 INTO STRICT result FROM effective q;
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
 -- Reuse the existing receipt and binding checks. Commit just the extension.
 IF i.approved_quote_reference LIKE 'storage-v1:%' THEN
  INSERT INTO tw_billing_private.organization_payment_receipts(invoice_id,provider,merchant_reference,provider_payment_id,provider_checkout_id,provider_event_id,paid_minor,currency,paid_at)
 VALUES(p_invoice,'paymongo',p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at);
  PERFORM tw_billing_private.credit_storage_v1(p_invoice);
  RETURN p_invoice;
 END IF;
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

CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO, YMD'
AS $function$
DECLARE before_row jsonb;after_row jsonb;old_org uuid;new_org uuid;org uuid;delta bigint;aid uuid;remaining bigint;allocated bigint:=0;consumed bigint:=0;released bigint:=0;sid uuid;case_reserve boolean:=false;case_finish boolean:=false;aux_attempt uuid;quota tw_identity.organization_database_quota_v1%rowtype;essential boolean:=false;net_growth bigint; effective_limit bigint;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
 -- Organization deletion is governed by existing domain foreign keys and
 -- authorization. Its quota row is removed by the FK; do not recreate it.
 IF TG_TABLE_NAME='organizations' AND TG_OP='DELETE' THEN RETURN NULL;END IF;
 IF TG_OP IN ('UPDATE','DELETE') THEN before_row:=to_jsonb(OLD);old_org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,before_row);END IF;
 IF TG_OP IN ('INSERT','UPDATE') THEN after_row:=to_jsonb(NEW);new_org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,after_row);END IF;
 IF TG_OP='UPDATE' AND old_org IS DISTINCT FROM new_org THEN RAISE EXCEPTION 'Organization quota scope cannot change' USING errcode='23514';END IF;
 org:=coalesce(new_org,old_org);
 IF org IS NULL THEN RETURN NULL;END IF;
 delta:=coalesce(tw_identity.database_quota_row_bytes_v1(after_row),0)-coalesce(tw_identity.database_quota_row_bytes_v1(before_row),0);
 IF TG_TABLE_NAME='organizations' AND TG_OP='INSERT' THEN INSERT INTO tw_identity.organization_database_quota_v1(org_id) VALUES(org);END IF;
 -- Serialize admission and entitlement settlement on the same organization
 -- quota row. Applies only to deliberately enrolled data-only organizations.
 SELECT * INTO STRICT quota FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
 IF quota.enforcement_enabled AND quota.policy_mode='data_only' THEN
  -- Do not enter a file lifecycle under the data-only enforcement policy,
  -- including equal-size updates. Existing data-only rules are permitted.
  IF TG_TABLE_NAME IN ('attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','committed_attachments','approval_output_drafts','approval_output_releases','approval_output_reservations','byos_destination_bindings','managed_destination_bindings','multipart_upload_parts','multipart_upload_sessions','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3')
  OR (TG_TABLE_NAME='group_attachment_plans' AND TG_OP<>'DELETE' AND (after_row->>'mode' IS DISTINCT FROM 'none' OR after_row->>'destination_id' IS NOT NULL))
  OR (TG_TABLE_NAME='approval_output_rule_versions' AND TG_OP<>'DELETE' AND (after_row->>'policy' IS DISTINCT FROM 'status_only' OR after_row->>'destination_id' IS NOT NULL))
  THEN RAISE EXCEPTION 'File lifecycle is unavailable for data-only quota enforcement' USING errcode='42501';END IF;
 END IF;
 -- New file reservations, claims and allocation increases are admissions.
 -- Do not use this paid-term predicate inside spend/observe/publish of
 -- already-claimed attempts; those have existing durable authorization.
 IF quota.enforcement_enabled AND quota.policy_mode='files' THEN
  IF (TG_TABLE_NAME IN ('attachment_reservations','approval_output_reservations','storage_attempts_v2') AND TG_OP='INSERT')
   OR (TG_TABLE_NAME='attachment_destinations' AND (TG_OP='INSERT' OR (TG_OP='UPDATE' AND
    ((after_row->>'quota_bytes')::bigint>(before_row->>'quota_bytes')::bigint
      OR (before_row->>'enabled'='false' AND after_row->>'enabled'='true')))))
  THEN
   PERFORM tw_identity.require_paid_file_allocation_v3(org,quota.additional_gb,
    CASE WHEN TG_TABLE_NAME='attachment_destinations' THEN (after_row->>'id')::uuid ELSE (after_row->>'destination_id')::uuid END);
  END IF;
 END IF;
 -- Canonical attempt and dispatch rows draw down their own durable completion
 -- reserve. Other lifecycle rows still need explicit integration before hard
 -- enforcement can be enabled. Do not release unknown work on timeout.
 IF TG_TABLE_NAME IN ('storage_attempts_v2','storage_dispatch_v2') THEN
  aid:=coalesce((after_row->>'attempt_id')::uuid,(before_row->>'attempt_id')::uuid);
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organization quota unavailable' USING errcode='23514';END IF;
  IF TG_TABLE_NAME='storage_attempts_v2' AND TG_OP='INSERT' THEN
   allocated:=65536::bigint+4096::bigint*(CASE WHEN after_row->>'transfer_kind'='multipart' THEN (after_row->>'part_count')::bigint+2 ELSE 1 END);
   IF allocated NOT BETWEEN 69632 AND 41033728 THEN RAISE EXCEPTION 'Invalid completion reserve geometry' USING errcode='23514';END IF;
   INSERT INTO tw_identity.database_attempt_completion_v1(attempt_id,org_id,initial_bytes,remaining_bytes) VALUES(aid,org,allocated,allocated);
  END IF;
  SELECT remaining_bytes INTO STRICT remaining FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aid AND org_id=org FOR UPDATE;
  consumed:=least(greatest(delta,0),remaining);
  IF TG_TABLE_NAME='storage_attempts_v2' AND TG_OP='UPDATE' AND before_row->>'published_at' IS NULL AND after_row->>'published_at' IS NOT NULL THEN
   released:=remaining-consumed;
  END IF;
  UPDATE tw_identity.database_attempt_completion_v1 SET remaining_bytes=remaining-consumed-released WHERE attempt_id=aid;
 END IF;
 -- Attribute exact auxiliary receipt rows to the original canonical attempt.
 -- Claim creation occurs before the canonical attempt row, so that initial
 -- charge is ordinary admission; only post-claim growth can consume its hold.
 IF TG_TABLE_NAME='attachment_transfer_attempts' AND TG_OP='UPDATE' THEN
  IF before_row->>'state' IS DISTINCT FROM after_row->>'state' OR before_row->>'generation' IS DISTINCT FROM after_row->>'generation' THEN
   SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
    WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.applicant_reservation_id=(after_row->>'reservation_id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
  END IF;
 ELSIF TG_TABLE_NAME='committed_attachments' AND TG_OP='INSERT' THEN
  SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
   WHERE a.applicant_reservation_id=(after_row->>'reservation_id')::uuid AND a.phase='stored' AND a.published_at IS NULL AND a.cleaned_at IS NULL;
 ELSIF TG_TABLE_NAME='approval_output_reservations' AND TG_OP='UPDATE' THEN
  IF (before_row->>'generation' IS NULL AND after_row->>'generation' IS NOT NULL)
   OR (before_row->>'committed_at' IS NULL AND after_row->>'committed_at' IS NOT NULL) THEN
   SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
    WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.output_reservation_id=(after_row->>'id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
  END IF;
 ELSIF TG_TABLE_NAME='storage_recovery_jobs_v2' AND TG_OP IN ('INSERT','UPDATE') THEN
  SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
   WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
 END IF;
 IF aux_attempt IS NOT NULL AND delta>0 THEN
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  SELECT remaining_bytes INTO STRICT remaining FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aux_attempt AND org_id=org FOR UPDATE;
  consumed:=least(delta,remaining);
  UPDATE tw_identity.database_attempt_completion_v1 SET remaining_bytes=remaining-consumed WHERE attempt_id=aux_attempt;
 END IF;
 -- Case reserves are deliberately separate from provider attempt reserves.
 -- Metadata edits, new attachments, form edits and unrelated audit events
 -- cannot draw down a case's completion budget.
 IF TG_TABLE_NAME='data_submissions' THEN
  sid:=coalesce((after_row->>'id')::uuid,(before_row->>'id')::uuid);
  IF TG_OP='INSERT' THEN
   IF after_row->>'status'='draft' THEN
    allocated:=32768;
    PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
    INSERT INTO tw_identity.database_case_completion_v1(submission_id,org_id,initial_bytes,remaining_bytes) VALUES(sid,org,allocated,allocated);
   END IF;
  ELSIF TG_OP='UPDATE' AND before_row->>'status'='draft' AND after_row->>'status' IN ('submitted','discarded') THEN
   case_reserve:=true;
  ELSIF TG_OP='UPDATE' AND before_row->>'status'='submitted' AND after_row->>'status'='submitted' AND (after_row-ARRAY['revision','updated_at']) IS NOT DISTINCT FROM (before_row-ARRAY['revision','updated_at']) THEN
   case_reserve:=true;
  END IF;
 ELSIF TG_TABLE_NAME IN ('data_case_events','data_case_workflow') THEN
  sid:=coalesce((after_row->>'submission_id')::uuid,(before_row->>'submission_id')::uuid);
  case_reserve:=true;
 ELSIF TG_TABLE_NAME='audit' AND TG_OP='INSERT' AND after_row->>'event' IN ('data_submission_received','data_draft_discarded','data_case_start_review','data_case_approve','data_case_reject','data_case_close') THEN
  sid:=(after_row->>'target_id')::uuid;
  case_reserve:=true;
  case_finish:=after_row->>'event' IN ('data_draft_discarded','data_case_close');
 END IF;
 IF case_reserve THEN
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  SELECT remaining_bytes INTO remaining FROM tw_identity.database_case_completion_v1 WHERE submission_id=sid AND org_id=org FOR UPDATE;
  IF FOUND THEN
   consumed:=least(greatest(delta,0),remaining);
   IF case_finish THEN released:=remaining-consumed;END IF;
   UPDATE tw_identity.database_case_completion_v1 SET remaining_bytes=remaining-consumed-released WHERE submission_id=sid;
  ELSIF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND enforcement_enabled) THEN
   RAISE EXCEPTION 'Case completion reserve unavailable' USING errcode='23514';
  END IF;
 END IF;
 -- All case transitions still pass the original domain authorization and
 -- finite workflow. Preserve bounded completion even if a reserve estimate
 -- is exhausted or a paid term ends. Other positive growth is admission.
 IF quota.enforcement_enabled THEN
  essential:=tw_identity.data_only_quota_essential_v2(TG_TABLE_NAME,TG_OP,before_row,after_row,case_reserve,delta);
  IF quota.policy_mode='files' THEN essential:=essential OR tw_identity.file_quota_completion_v3(TG_TABLE_NAME,TG_OP,before_row,after_row,org,delta);END IF;
  net_growth:=delta+allocated-consumed-released;
  IF NOT essential AND net_growth>0 THEN
   SELECT (1::bigint+a.extra_db)*1000000000 INTO effective_limit
   FROM tw_billing_private.storage_capacity_v1(org,clock_timestamp()) a WHERE a.base_db=quota.additional_gb;
  END IF;
  IF NOT essential AND TG_OP<>'DELETE' AND (TG_OP='INSERT' OR delta>0 OR allocated>0
   OR (TG_TABLE_NAME='groups' AND before_row->>'status' IS DISTINCT FROM after_row->>'status' AND after_row->>'status'='active')) THEN
   IF (quota.policy_mode='data_only' AND tw_billing_private.paid_database_term_matches_v2(org,quota.additional_gb) IS DISTINCT FROM true)
    OR (quota.policy_mode='files' AND tw_billing_private.paid_managed_bytes_v3(org,quota.additional_gb) IS NULL) THEN
    RAISE EXCEPTION 'Current organization subscription required' USING errcode='42501';
   END IF;
   IF net_growth>0 AND quota.used_bytes+quota.reserved_bytes+net_growth>effective_limit THEN
    RAISE EXCEPTION 'Organization database capacity unavailable' USING errcode='23514';
   END IF;
  END IF;
 END IF;
 IF delta=0 AND allocated=0 AND consumed=0 AND released=0 THEN RETURN NULL;END IF;
 UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=q.used_bytes+delta,reserved_bytes=q.reserved_bytes+allocated-consumed-released
 WHERE q.org_id=org AND q.used_bytes+delta>=0
 AND q.reserved_bytes+allocated-consumed-released>=0
 AND (delta+allocated-consumed-released<=0 OR NOT q.enforcement_enabled OR essential OR (effective_limit IS NOT NULL AND q.used_bytes+q.reserved_bytes+delta+allocated-consumed-released<=effective_limit));
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Organization database capacity unavailable' USING errcode='23514';
 END IF;
 RETURN NULL;
END $function$
;
