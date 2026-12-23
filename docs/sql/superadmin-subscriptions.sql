-- Apply in a transaction after independent-storage, annual-renewals and pending-annual-plan.
-- No initial administrators, changes to the payment ledger or file service switches.
SET LOCAL lock_timeout='4s';
SET LOCAL statement_timeout='30s';

CREATE TABLE tw_billing_private.subscription_admins_v1 (
 principal_id uuid PRIMARY KEY REFERENCES tw_identity.principals(id),
 granted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 enabled boolean NOT NULL DEFAULT true
);
CREATE TABLE tw_billing_private.manual_subscriptions_v1 (
 sequence bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 request_id uuid NOT NULL UNIQUE,
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 administrator uuid NOT NULL REFERENCES tw_identity.principals(id),
 action text NOT NULL CHECK(action IN ('activate','configure')),
 prior_version text NOT NULL,
 staff integer NOT NULL CHECK(staff BETWEEN 0 AND 999999999),
 extra_db integer NOT NULL CHECK(extra_db BETWEEN 0 AND 100000),
 extra_tb integer NOT NULL CHECK(extra_tb BETWEEN 0 AND 1000),
 starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL CHECK(ends_at>starts_at),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX manual_subscriptions_by_org ON tw_billing_private.manual_subscriptions_v1(org_id,sequence DESC);
CREATE TRIGGER keep_manual_history BEFORE UPDATE OR DELETE OR TRUNCATE
 ON tw_billing_private.manual_subscriptions_v1 FOR EACH STATEMENT
 EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();
ALTER TABLE tw_billing_private.subscription_admins_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_billing_private.manual_subscriptions_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.subscription_admins_v1,tw_billing_private.manual_subscriptions_v1
 FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON SEQUENCE tw_billing_private.manual_subscriptions_v1_sequence_seq
 FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION tw_billing_private.manual_term_v1(p_org uuid,p_at timestamptz)
RETURNS SETOF tw_billing_private.manual_subscriptions_v1 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $term$
 SELECT t.* FROM tw_billing_private.manual_subscriptions_v1 t
 WHERE t.org_id=p_org AND t.starts_at<=p_at AND p_at<t.ends_at AND t.recorded_at<=p_at
 ORDER BY t.sequence DESC LIMIT 1
$term$;

-- Keep online coverage and add-ons unchanged. Manual access never creates an invoice or receipt.
CREATE OR REPLACE FUNCTION tw_billing_private.storage_capacity_v1(p_org uuid,p_at timestamptz)
RETURNS TABLE(ends_at timestamptz,staff_seats integer,base_db integer,extra_db integer,extra_tb integer)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $capacity$
 WITH paid AS MATERIALIZED (SELECT * FROM tw_billing_private.annual_coverage_v2(p_org,p_at))
 SELECT a.ends_at,a.staff_seats,a.extra_db,
   (a.extra_db+coalesce(sum(t.units) FILTER(WHERE t.kind='database'),0))::integer,
   (a.extra_tb+coalesce(sum(t.units) FILTER(WHERE t.kind='files'),0))::integer
 FROM paid a LEFT JOIN tw_billing_private.storage_terms_v1 t
 ON t.org_id=p_org AND t.starts_at<=p_at AND p_at<t.ends_at
 GROUP BY a.ends_at,a.staff_seats,a.extra_db,a.extra_tb
 UNION ALL
 SELECT m.ends_at,m.staff,m.extra_db,m.extra_db,m.extra_tb
 FROM tw_billing_private.manual_term_v1(p_org,p_at) m WHERE NOT EXISTS(SELECT FROM paid)
$capacity$;

CREATE FUNCTION tw_billing_private.last_subscription_end_v1(p_org uuid)
RETURNS timestamptz LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $last$
 SELECT greatest(
  (SELECT max(i.period_end) FROM tw_billing_private.organization_payment_receipts r
   JOIN tw_billing_private.organization_invoices i USING(invoice_id)
   WHERE i.org_id=p_org AND i.approved_quote_reference NOT LIKE 'storage-v1:%' AND i.period_end<=statement_timestamp()),
  (SELECT max(ends_at) FROM tw_billing_private.manual_subscriptions_v1
   WHERE org_id=p_org AND ends_at<=statement_timestamp()))
$last$;

CREATE OR REPLACE FUNCTION tw_billing_private.access_v1(p_org uuid, p_actor uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT CASE WHEN a.ends_at IS NULL THEN
  CASE WHEN tw_billing_private.last_subscription_end_v1(o.id) IS NOT NULL THEN 'expired' ELSE 'unsubscribed' END
 WHEN o.owner_id=p_actor OR EXISTS (SELECT 1 FROM tw_billing_private.roster_v1(o.id) s WHERE s.principal=p_actor AND s.position_no<=a.staff_seats)
 THEN 'active' ELSE 'seat_required' END
 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id
 LEFT JOIN tw_billing_private.annual_term_v1(o.id) a ON true
 WHERE o.id=p_org AND o.status='active' AND m.status='active' AND m.principal_id=p_actor
$function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.subscription_summary_v1(p_org uuid, p_actor uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('access',tw_billing_private.access_v1(o.id,p_actor)) ||
 CASE WHEN p_actor=o.owner_id THEN jsonb_build_object(
  'staffSeats',coalesce(t.staff_seats,0),'expiresAt',coalesce(t.ends_at,tw_billing_private.last_subscription_end_v1(o.id)),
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

-- Serialize either payment path with administrative activation on the same organization.
CREATE FUNCTION tw_billing_private.guard_manual_access_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $guard$
BEGIN
 PERFORM 1 FROM tw_identity.organizations WHERE id=NEW.org_id FOR UPDATE;
 IF EXISTS(SELECT FROM tw_billing_private.manual_term_v1(NEW.org_id,clock_timestamp()))
 THEN RAISE EXCEPTION 'An administrator subscription is active' USING errcode='40001'; END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER guard_manual_checkout BEFORE INSERT ON tw_billing_private.annual_checkout_claims_v1
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.guard_manual_access_v1();
CREATE TRIGGER guard_manual_invoice BEFORE INSERT ON tw_billing_private.organization_invoices
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.guard_manual_access_v1();

CREATE FUNCTION tw_billing_private.subscription_target_v1(p_org uuid,p_at timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $target$
 SELECT jsonb_build_object('organizationId',o.id,'name',o.name,
  'state',CASE WHEN EXISTS(SELECT FROM tw_billing_private.annual_checkout_claims_v1 c WHERE c.org_id=o.id AND NOT c.settled)
   OR EXISTS(SELECT FROM tw_billing_private.organization_invoices i WHERE i.org_id=o.id AND i.period_end>p_at)
   OR EXISTS(SELECT FROM tw_billing_private.storage_terms_v1 t WHERE t.org_id=o.id AND t.ends_at>p_at)
   THEN 'protected' WHEN s.sequence IS NOT NULL THEN 'manual' ELSE 'available' END,
  'endsAt',s.ends_at,'staffSeats',coalesce(s.staff,r.staff,0),
  'additionalDatabaseGb',coalesce(s.extra_db,r.extra_db,q.additional_gb,0),
  'managedStorageTb',coalesce(s.extra_tb,r.extra_tb,0),
  'savedPlan',r.org_id IS NOT NULL,
  'version',encode(sha256(convert_to(jsonb_build_array(o.id,o.owner_id,o.name,r.revision,r.saved_at,
    r.staff,r.extra_db,r.extra_tb,s.sequence,q.additional_gb,q.enforcement_enabled,q.policy_mode)::text,'UTF8')),'hex'))
 FROM tw_identity.organizations o
 JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id AND m.status='active'
 JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=o.id
 LEFT JOIN tw_billing_private.annual_reviews_v1 r ON r.org_id=o.id AND r.owner_id=o.owner_id
 LEFT JOIN tw_billing_private.manual_term_v1(o.id,p_at) s ON true
 WHERE o.id=p_org AND o.status='active'
$target$;

CREATE FUNCTION tw_billing_private.manage_subscription_v1(p_actor uuid,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $manage$
DECLARE
 op text:=p_input->>'action'; term text; org uuid; req uuid; v text; at_time timestamptz;
 seats integer; db integer; tb integer; start_at timestamptz; end_at timestamptz;
 target jsonb; items jsonb; prior tw_billing_private.manual_subscriptions_v1%rowtype;
 quota tw_identity.organization_database_quota_v1%rowtype;
BEGIN
 PERFORM 1 FROM tw_billing_private.subscription_admins_v1 a
 JOIN tw_identity.principals p ON p.id=a.principal_id AND p.state='active'
 WHERE a.principal_id=p_actor AND a.enabled FOR SHARE OF a,p;
 IF NOT FOUND THEN
  IF op='access' THEN RETURN jsonb_build_object('superadmin',false); END IF;
  RAISE EXCEPTION 'Superadmin required' USING errcode='42501';
 END IF;
 IF op='access' THEN RETURN jsonb_build_object('superadmin',true); END IF;
 IF op='list' THEN
  term:=lower(btrim(coalesce(p_input->>'search','')));
  IF length(term)>120 THEN RAISE EXCEPTION 'Invalid search' USING errcode='22023'; END IF;
  SELECT coalesce(jsonb_agg(x.item ORDER BY x.name,x.id) FILTER(WHERE x.item IS NOT NULL),'[]'::jsonb)
  INTO items FROM (
   SELECT o.name,o.id,tw_billing_private.subscription_target_v1(o.id,statement_timestamp()) item
   FROM tw_identity.organizations o WHERE o.status='active'
    AND (term='' OR strpos(lower(o.name),term)>0 OR o.id::text=term)
   ORDER BY o.name,o.id LIMIT 25
  ) x;
  RETURN jsonb_build_object('organizations',items);
 END IF;
 IF op IS NULL OR op NOT IN ('activate','configure') OR
  (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(p_input) k)
   IS DISTINCT FROM ARRAY['action','additionalDatabaseGb','managedStorageTb','organizationId','requestId','staffSeats','version']
  OR EXISTS(SELECT FROM unnest(ARRAY['staffSeats','additionalDatabaseGb','managedStorageTb']) k
     WHERE jsonb_typeof(p_input->k)<>'number' OR (p_input->>k)!~'^[0-9]{1,9}$')
 THEN RAISE EXCEPTION 'Invalid subscription' USING errcode='22023'; END IF;
 org:=(p_input->>'organizationId')::uuid; req:=(p_input->>'requestId')::uuid; v:=p_input->>'version';
 seats:=(p_input->>'staffSeats')::integer; db:=(p_input->>'additionalDatabaseGb')::integer;
 tb:=(p_input->>'managedStorageTb')::integer;
 IF org IS NULL OR req IS NULL OR v IS NULL OR db>100000 OR tb>1000
 THEN RAISE EXCEPTION 'Invalid subscription' USING errcode='22023'; END IF;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m
  ON m.org_id=o.id AND m.principal_id=o.owner_id AND m.status='active'
  WHERE o.id=org AND o.status='active' FOR UPDATE OF o,m;
 IF NOT FOUND THEN RAISE EXCEPTION 'Organization unavailable' USING errcode='42501'; END IF;
 SELECT * INTO STRICT quota FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
 SELECT * INTO prior FROM tw_billing_private.manual_subscriptions_v1 WHERE request_id=req;
 IF FOUND THEN
  IF (prior.org_id,prior.administrator,prior.action,prior.prior_version,prior.staff,prior.extra_db,prior.extra_tb)
    IS DISTINCT FROM (org,p_actor,op,v,seats,db,tb)
  THEN RAISE EXCEPTION 'Request changed' USING errcode='40001'; END IF;
  RETURN jsonb_build_object('organizationId',org,'requestId',req,'endsAt',prior.ends_at);
 END IF;
 at_time:=clock_timestamp();
 target:=tw_billing_private.subscription_target_v1(org,at_time);
 IF target->>'version' IS DISTINCT FROM v OR (target->>'state') IS DISTINCT FROM
  (CASE WHEN op='activate' THEN 'available' ELSE 'manual' END)
 THEN RAISE EXCEPTION 'Subscription changed' USING errcode='40001'; END IF;
 IF (quota.enforcement_enabled AND quota.additional_gb IS DISTINCT FROM db)
 OR quota.used_bytes+quota.reserved_bytes>(1::bigint+db)*1000000000
 OR (SELECT coalesce(sum(quota_bytes),0) FROM tw_identity.attachment_destinations
     WHERE org_id=org AND mode='talaworks_managed')>1000000000::bigint+tb::bigint*1000000000000
 THEN RAISE EXCEPTION 'Capacity conflict' USING errcode='40001'; END IF;
 IF op='activate' THEN
  start_at:=at_time; end_at:=at_time+interval '12 months';
 ELSE
  SELECT starts_at,ends_at INTO STRICT start_at,end_at FROM tw_billing_private.manual_term_v1(org,at_time);
 END IF;
 INSERT INTO tw_billing_private.manual_subscriptions_v1
  (request_id,org_id,administrator,action,prior_version,staff,extra_db,extra_tb,starts_at,ends_at,recorded_at)
 VALUES(req,org,p_actor,op,v,seats,db,tb,start_at,end_at,at_time);
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=db
  WHERE org_id=org AND additional_gb IS DISTINCT FROM db;
 RETURN jsonb_build_object('organizationId',org,'requestId',req,'endsAt',end_at);
END $manage$;

REVOKE ALL ON FUNCTION tw_billing_private.manual_term_v1(uuid,timestamptz),
 tw_billing_private.last_subscription_end_v1(uuid),tw_billing_private.guard_manual_access_v1(),
 tw_billing_private.subscription_target_v1(uuid,timestamptz),
 tw_billing_private.manage_subscription_v1(uuid,jsonb)
 FROM PUBLIC,anon,authenticated,service_role;

-- The actor always comes from the signed-in, verified TalaWorks session.
CREATE FUNCTION tw_identity.subscription_admin_v1(p_input jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path='' AS $admin$
 SELECT tw_billing_private.manage_subscription_v1(tw_identity.actor(),p_input)
$admin$;
CREATE FUNCTION public.tw_c2_subscription_admin(p_input jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_identity.subscription_admin_v1(p_input)
$rpc$;
REVOKE ALL ON FUNCTION tw_identity.subscription_admin_v1(jsonb), public.tw_c2_subscription_admin(jsonb)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION tw_identity.subscription_admin_v1(jsonb),public.tw_c2_subscription_admin(jsonb) TO authenticated;
