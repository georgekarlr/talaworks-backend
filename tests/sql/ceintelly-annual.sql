BEGIN;
-- Sandbox regression. Run inside a transaction and roll back, never commit.
DO $case$
DECLARE
 org uuid:=gen_random_uuid(); owner_arg uuid; item uuid:=gen_random_uuid();
 token text:=encode(extensions.gen_random_bytes(32),'hex'); amount bigint; ver integer;
 payload jsonb; result jsonb; until_time timestamptz;
BEGIN
 SELECT id INTO STRICT owner_arg FROM tw_identity.principals WHERE state='active' LIMIT 1;
 INSERT INTO tw_identity.organizations(id,owner_id,name) VALUES(org,owner_arg,'Temporary QR regression');
 INSERT INTO tw_identity.memberships(org_id,principal_id) VALUES(org,owner_arg);
 INSERT INTO tw_identity.organization_database_quota_v1(org_id) VALUES(org) ON CONFLICT DO NOTHING;
 SELECT version,base_minor+seat_minor*2+file_minor INTO ver,amount
 FROM tw_billing_private.annual_php_prices_v1 ORDER BY version DESC LIMIT 1;
 INSERT INTO tw_billing_private.annual_reviews_v1(org_id,owner_id,revision,price_version,staff,extra_db,extra_tb)
 VALUES(org,owner_arg,1,ver,2,0,1);
 payload:=jsonb_build_object('action','bind','org',org,'owner',owner_arg,'id',item,'plan',jsonb_build_array(2,0,1),
   'ref',repeat('b',64),'intent','pi_regression','amount',amount,'version',ver,'revision',1,
   'expires',floor(extract(epoch FROM now()))+1800);
 BEGIN
   PERFORM public.tw_ceintelly_v1(payload);
   RAISE EXCEPTION 'Missing credential accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO tw_collection.verifier VALUES(true,sha256(convert_to(token,'UTF8')))
 ON CONFLICT(singleton) DO UPDATE SET fingerprint=excluded.fingerprint;
 PERFORM set_config('request.headers',jsonb_build_object('x-tw-collection',token)::text,true);
 PERFORM public.tw_ceintelly_v1(payload);
 PERFORM public.tw_ceintelly_v1(payload);
 payload:=payload||jsonb_build_object('action','settle','payment','pay_regression','event','evt_regression',
   'paidAt',floor(extract(epoch FROM clock_timestamp())));
 BEGIN
   PERFORM public.tw_ceintelly_v1(payload||'{"amount":1}'::jsonb);
   RAISE EXCEPTION 'Wrong amount accepted';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Order mismatch' THEN RAISE; END IF; END;
 result:=public.tw_ceintelly_v1(payload);
 SELECT ends_at INTO STRICT until_time FROM tw_billing_private.annual_coverage_v2(org,clock_timestamp());
 IF result->>'applied' IS DISTINCT FROM item::text OR public.tw_ceintelly_v1(payload) IS DISTINCT FROM result
   OR NOT EXISTS(SELECT FROM tw_billing_private.annual_coverage_v2(org,clock_timestamp())
     WHERE ends_at=until_time AND ends_at=starts_at+interval '12 months' AND staff_seats=2 AND extra_tb=1)
   THEN RAISE EXCEPTION 'Grant failed'; END IF;
 BEGIN
   PERFORM public.tw_ceintelly_v1(payload||'{"payment":"pay_other"}'::jsonb);
   RAISE EXCEPTION 'Wrong payment accepted';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Receipt mismatch' THEN RAISE; END IF; END;
END $case$;
SELECT true AS regression_passed;
ROLLBACK;
