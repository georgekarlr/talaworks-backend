-- Owner-only annual review. No invoice, checkout or entitlement side effects.
SET LOCAL lock_timeout='5s';
CREATE TABLE tw_billing_private.annual_reviews_v1 (
 org_id uuid PRIMARY KEY REFERENCES tw_identity.organizations(id) ON DELETE CASCADE,
 owner_id uuid NOT NULL,
 revision integer NOT NULL CHECK (revision BETWEEN 1 AND 2147483646),
 staff integer NOT NULL CHECK (staff BETWEEN 0 AND 999999999),
 extra_db integer NOT NULL CHECK (extra_db BETWEEN 0 AND 100000),
 extra_tb integer NOT NULL CHECK (extra_tb BETWEEN 0 AND 1000),
 saved_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE tw_billing_private.annual_reviews_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.annual_reviews_v1 FROM PUBLIC,anon,authenticated,service_role;
CREATE POLICY private_review_only ON tw_billing_private.annual_reviews_v1
 FOR ALL TO PUBLIC USING (false) WITH CHECK (false);

CREATE FUNCTION tw_billing_private.annual_review_total_v1(staff integer,extra_db integer,extra_tb integer)
RETURNS bigint LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path='' AS $total$
 SELECT 34800::bigint+1200::bigint*staff+1200::bigint*extra_db+12000::bigint*extra_tb
 WHERE staff BETWEEN 0 AND 999999999 AND extra_db BETWEEN 0 AND 100000 AND extra_tb BETWEEN 0 AND 1000
$total$;
REVOKE ALL ON FUNCTION tw_billing_private.annual_review_total_v1(integer,integer,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION tw_identity.annual_review_v1(p_org uuid,p_revision integer,p_staff integer,p_db integer,p_tb integer)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $review$
DECLARE
 actor_id uuid:=tw_identity.actor();
 item tw_billing_private.annual_reviews_v1%rowtype;
 saving boolean:=p_revision IS NOT NULL;
BEGIN
 -- Owners must be able to plan before the first paid term or after expiry.
 IF saving THEN
  PERFORM 1 FROM tw_identity.organizations o WHERE o.id=p_org AND o.owner_id=actor_id AND o.status='active' FOR UPDATE;
 ELSE
  PERFORM 1 FROM tw_identity.organizations o WHERE o.id=p_org AND o.owner_id=actor_id AND o.status='active' FOR SHARE;
 END IF;
 IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM tw_identity.memberships m WHERE m.org_id=p_org AND m.principal_id=actor_id AND m.status='active')
 THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;
 SELECT * INTO item FROM tw_billing_private.annual_reviews_v1 WHERE org_id=p_org AND owner_id=actor_id;
 IF saving THEN
  IF p_revision NOT BETWEEN 0 AND 2147483645 OR tw_billing_private.annual_review_total_v1(p_staff,p_db,p_tb) IS NULL
  THEN RAISE EXCEPTION 'Invalid review' USING errcode='22023'; END IF;
  IF coalesce(item.revision,0)=p_revision THEN
   INSERT INTO tw_billing_private.annual_reviews_v1(org_id,owner_id,revision,staff,extra_db,extra_tb)
   VALUES(p_org,actor_id,p_revision+1,p_staff,p_db,p_tb)
   ON CONFLICT(org_id) DO UPDATE SET owner_id=excluded.owner_id,revision=excluded.revision,
    staff=excluded.staff,extra_db=excluded.extra_db,extra_tb=excluded.extra_tb,saved_at=excluded.saved_at
   RETURNING * INTO item;
  ELSIF (item.revision,item.staff,item.extra_db,item.extra_tb) IS DISTINCT FROM (p_revision+1,p_staff,p_db,p_tb)
  THEN RAISE EXCEPTION 'Refresh annual review' USING errcode='40001'; END IF;
 ELSIF p_staff IS NOT NULL OR p_db IS NOT NULL OR p_tb IS NOT NULL THEN
  RAISE EXCEPTION 'Invalid review' USING errcode='22023';
 END IF;
 RETURN jsonb_build_object('organizationId',p_org,'currency','USD','months',12,'revision',coalesce(item.revision,0),
  'staffSeats',coalesce(item.staff,0),'additionalDatabaseGb',coalesce(item.extra_db,0),'managedStorageTb',coalesce(item.extra_tb,0),
  'annualMinor',tw_billing_private.annual_review_total_v1(coalesce(item.staff,0),coalesce(item.extra_db,0),coalesce(item.extra_tb,0)),
  'savedAt',item.saved_at,'checkoutAvailable',false);
END
$review$;
CREATE FUNCTION public.tw_c2_annual_review(p_org uuid,p_revision integer,p_staff integer,p_db integer,p_tb integer)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_identity.annual_review_v1(p_org,p_revision,p_staff,p_db,p_tb)
$rpc$;
REVOKE ALL ON FUNCTION tw_identity.annual_review_v1(uuid,integer,integer,integer,integer),
 public.tw_c2_annual_review(uuid,integer,integer,integer,integer) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION tw_identity.annual_review_v1(uuid,integer,integer,integer,integer),
 public.tw_c2_annual_review(uuid,integer,integer,integer,integer) TO authenticated;

DO $test$
BEGIN
 IF tw_billing_private.annual_review_total_v1(9,5,1) IS DISTINCT FROM 63600 OR
 tw_billing_private.annual_review_total_v1(0,0,0) IS DISTINCT FROM 34800 OR
 tw_billing_private.annual_review_total_v1(-1,0,0) IS NOT NULL OR
 has_table_privilege('authenticated','tw_billing_private.annual_reviews_v1','SELECT') OR
 has_function_privilege('anon','public.tw_c2_annual_review(uuid,integer,integer,integer,integer)','EXECUTE')
 THEN RAISE EXCEPTION 'Annual review validation failed'; END IF;
END
$test$;
