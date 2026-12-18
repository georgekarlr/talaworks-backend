-- PHP catalog. Prices are integer centavos, and every publication creates a new version.
SET LOCAL lock_timeout='5s';
CREATE TABLE tw_billing_private.annual_php_prices_v1(
 version integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 base_minor bigint NOT NULL CHECK(base_minor BETWEEN 1 AND 9007199254740991),
 seat_minor bigint NOT NULL CHECK(seat_minor BETWEEN 1 AND 9007199254740991),
 database_minor bigint NOT NULL CHECK(database_minor BETWEEN 1 AND 9007199254740991),
 file_minor bigint NOT NULL CHECK(file_minor BETWEEN 1 AND 9007199254740991),
 published_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE tw_billing_private.annual_php_prices_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.annual_php_prices_v1 FROM PUBLIC,anon,authenticated,service_role;
CREATE POLICY private_prices_only ON tw_billing_private.annual_php_prices_v1
 FOR ALL TO PUBLIC USING (false) WITH CHECK (false);
CREATE TRIGGER keep_php_history BEFORE UPDATE OR DELETE ON tw_billing_private.annual_php_prices_v1
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();

CREATE FUNCTION tw_billing_private.publish_annual_php_v1(p_expected integer,p_base numeric,p_seat numeric,p_database numeric,p_file numeric)
RETURNS integer LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $prices$
DECLARE result integer;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Administrator required' USING errcode='42501'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY[p_base,p_seat,p_database,p_file]) val
  WHERE val IS NULL OR val<0.01 OR val>90071992547409.91 OR val<>round(val,2)) THEN
  RAISE EXCEPTION 'Four positive PHP prices required' USING errcode='22023'; END IF;
 LOCK TABLE tw_billing_private.annual_php_prices_v1 IN SHARE ROW EXCLUSIVE MODE;
 IF p_expected IS DISTINCT FROM (SELECT coalesce(max(version),0) FROM tw_billing_private.annual_php_prices_v1) THEN
  RAISE EXCEPTION 'Price version changed' USING errcode='40001'; END IF;
 INSERT INTO tw_billing_private.annual_php_prices_v1(base_minor,seat_minor,database_minor,file_minor)
 VALUES(p_base*100,p_seat*100,p_database*100,p_file*100) RETURNING version INTO result;
 RETURN result;
END
$prices$;
REVOKE ALL ON FUNCTION tw_billing_private.publish_annual_php_v1(integer,numeric,numeric,numeric,numeric) FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE tw_billing_private.annual_reviews_v1 ADD COLUMN price_version integer REFERENCES tw_billing_private.annual_php_prices_v1(version);
REVOKE EXECUTE ON FUNCTION tw_identity.annual_review_v1(uuid,integer,integer,integer,integer),
 public.tw_c2_annual_review(uuid,integer,integer,integer,integer) FROM authenticated;
CREATE FUNCTION tw_identity.php_review_v1(p_org uuid,p_revision integer,p_staff integer,p_db integer,p_tb integer,p_version integer)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $php$
DECLARE rates tw_billing_private.annual_php_prices_v1%rowtype;
 review jsonb; saved integer; amount numeric;
BEGIN
 IF p_revision IS NOT NULL THEN LOCK TABLE tw_billing_private.annual_php_prices_v1 IN SHARE MODE; END IF;
 SELECT * INTO rates FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1;
 IF p_revision IS NULL AND p_version IS NOT NULL THEN RAISE EXCEPTION 'Invalid request' USING errcode='22023'; END IF;
 IF p_revision IS NOT NULL AND p_version IS DISTINCT FROM coalesce(rates.version,0)
 THEN RAISE EXCEPTION 'Refresh prices' USING errcode='40001'; END IF;
 -- Keep the recorded version stable on ambiguous retries.
 IF p_revision IS NOT NULL THEN
  PERFORM 1 FROM tw_identity.organizations o WHERE o.id=p_org AND o.owner_id=tw_identity.actor() AND o.status='active' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;
  IF EXISTS(SELECT 1 FROM tw_billing_private.annual_reviews_v1 r WHERE r.org_id=p_org AND r.owner_id=tw_identity.actor()
   AND r.revision<>p_revision AND r.price_version IS DISTINCT FROM rates.version)
  THEN RAISE EXCEPTION 'Refresh review' USING errcode='40001';END IF;
 END IF;
 review:=tw_identity.annual_review_v1(p_org,p_revision,p_staff,p_db,p_tb);
 SELECT price_version INTO saved FROM tw_billing_private.annual_reviews_v1 WHERE org_id=p_org AND owner_id=tw_identity.actor();
 IF p_revision IS NOT NULL THEN
  UPDATE tw_billing_private.annual_reviews_v1 SET price_version=rates.version
   WHERE org_id=p_org AND owner_id=tw_identity.actor() AND revision=p_revision+1 AND price_version IS DISTINCT FROM rates.version;
  saved:=rates.version;
 END IF;
 amount:=rates.base_minor::numeric+rates.seat_minor::numeric*(review->>'staffSeats')::integer
    +rates.database_minor::numeric*(review->>'additionalDatabaseGb')::integer+rates.file_minor::numeric*(review->>'managedStorageTb')::integer;
 IF amount>9007199254740991 THEN RAISE EXCEPTION 'Total outside supported range' USING errcode='22023'; END IF;
 RETURN (review-'annualMinor'-'currency')||jsonb_build_object('currency','PHP','annualMinor',amount,
  'version',coalesce(rates.version,0),'savedVersion',coalesce(saved,0),
  'prices',CASE WHEN rates.version IS NOT NULL THEN jsonb_build_object('base',rates.base_minor,
   'staff',rates.seat_minor,'database',rates.database_minor,'files',rates.file_minor) ELSE NULL END);
END
$php$;
CREATE FUNCTION public.tw_c2_php_review(p_org uuid,p_revision integer,p_staff integer,p_db integer,p_tb integer,p_version integer)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_identity.php_review_v1(p_org,p_revision,p_staff,p_db,p_tb,p_version)
$rpc$;
REVOKE ALL ON FUNCTION tw_identity.php_review_v1(uuid,integer,integer,integer,integer,integer),
 public.tw_c2_php_review(uuid,integer,integer,integer,integer,integer) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION tw_identity.php_review_v1(uuid,integer,integer,integer,integer,integer),
 public.tw_c2_php_review(uuid,integer,integer,integer,integer,integer) TO authenticated;

-- Public list prices only. No account, purchase, history or merchant information.
CREATE FUNCTION tw_identity.annual_php_catalog_v1()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $catalog$
 SELECT jsonb_build_object('currency','PHP','months',12,'version',coalesce(p.version,0),
  'prices',CASE WHEN p.version IS NULL THEN NULL ELSE jsonb_build_object('base',p.base_minor,
  'staff',p.seat_minor,'database',p.database_minor,'files',p.file_minor) END,'checkoutAvailable',false)
 FROM (SELECT 1) seed LEFT JOIN (SELECT * FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1) p ON true
$catalog$;
CREATE FUNCTION public.tw_c2_annual_prices()
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $p$
 SELECT tw_identity.annual_php_catalog_v1()
$p$;
REVOKE ALL ON FUNCTION public.tw_c2_annual_prices(),tw_identity.annual_php_catalog_v1() FROM PUBLIC,service_role;
GRANT EXECUTE ON FUNCTION public.tw_c2_annual_prices(),tw_identity.annual_php_catalog_v1() TO anon,authenticated;
DO $check$
BEGIN
 IF has_function_privilege('authenticated','tw_billing_private.publish_annual_php_v1(integer,numeric,numeric,numeric,numeric)','execute')
 OR has_function_privilege('anon','public.tw_c2_php_review(uuid,integer,integer,integer,integer,integer)','execute')
 OR public.tw_c2_annual_prices()->>'currency' IS DISTINCT FROM 'PHP'
 THEN RAISE EXCEPTION 'Catalog checks failed'; END IF;
END
$check$;
