-- F.4 isolated provider-admission fixture. Never run against an existing project.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF current_database()<>'talaworks_billing_provider_fixture' OR current_setting('listen_addresses')<>'' OR to_regnamespace('tw_billing_private') IS NOT NULL THEN
  RAISE EXCEPTION 'Fresh Unix-socket-only disposable fixture required';
 END IF;
END $guard$;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE authenticator NOLOGIN NOINHERIT;
CREATE ROLE service_role NOLOGIN NOINHERIT;
CREATE ROLE supabase_auth_admin NOLOGIN NOINHERIT;
CREATE ROLE tw_attachment_http_transfer NOLOGIN;
CREATE ROLE tw_attachment_http_cleanup NOLOGIN;
CREATE ROLE tw_attachment_http_owner NOLOGIN;
CREATE ROLE tw_attachment_http_cleanup_owner NOLOGIN;
CREATE ROLE tw_attachment_http_guard_owner NOLOGIN;
CREATE ROLE tw_attachment_http_hook_owner NOLOGIN;
GRANT anon,authenticated TO authenticator;
CREATE SCHEMA extensions;
CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
CREATE SCHEMA tw_billing_private;
\ir ../../docs/sql/review-billing-provider-admission-13d21f4.sql

-- The shipped candidate must have no executable public role and no table access.
DO $privilege$
DECLARE r text; tbl text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','authenticator','service_role','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'] LOOP
  IF has_function_privilege(r,'public.tw_billing_provider_admit_v1(text,text)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected execute grant: %',r; END IF;
  FOREACH tbl IN ARRAY ARRAY['provider_edge_config_v1','provider_edge_nonce_v1','provider_edge_window_v1'] LOOP
   IF has_table_privilege(r,'tw_billing_private.'||tbl,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'Unexpected table access: % %',r,tbl; END IF;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_billing_private' AND c.relkind='r' AND NOT c.relrowsecurity) THEN RAISE EXCEPTION 'Missing RLS'; END IF;
END $privilege$;

BEGIN;
-- Temporary test-only key and grant; rolled back below.
INSERT INTO tw_billing_private.provider_edge_config_v1 VALUES(true,decode(repeat('1d',32),'hex'),1);
GRANT EXECUTE ON FUNCTION public.tw_billing_provider_admit_v1(text,text) TO anon,authenticated;
-- Avoid an ambiguous minute rollover during the sequential allowance checks.
DO $make$
DECLARE ts bigint; e text; sig text; domain text; i integer; expiry bigint; all_proofs jsonb:='[]'::jsonb;
BEGIN
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF ts%60>=50 THEN PERFORM pg_sleep(61-ts%60); END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 FOR i IN 1..6 LOOP
  expiry:=CASE WHEN i=3 THEN ts-1 WHEN i=4 THEN ts+90 ELSE ts+30 END;
  e:=jsonb_build_object('version',1,'expiresAt',expiry,'nonce',('10000000-0000-4000-8000-00000000000'||i)::uuid)::text;
  domain:=CASE WHEN i=5 THEN 'talaworks-billing-edge-v1' ELSE 'talaworks-billing-provider-admission-v1' END;
  sig:=encode(extensions.hmac(convert_to(domain||chr(10)||e,'UTF8'),decode(repeat('1d',32),'hex'),'sha256'),'hex');
  IF i=6 THEN sig:=repeat('0',64); END IF;
  all_proofs:=all_proofs||jsonb_build_array(jsonb_build_object('envelope',e,'signature',sig));
 END LOOP;
 PERFORM set_config('talaworks.fixture_proofs',all_proofs::text,true);
END $make$;

-- Even a signed proof with EXECUTE must not pass the wrong session identity.
SET LOCAL ROLE anon;
DO $wrong_session$
DECLARE p jsonb:=(current_setting('talaworks.fixture_proofs')::jsonb)->0;
BEGIN
 BEGIN
  PERFORM public.tw_billing_provider_admit_v1(p->>'envelope',p->>'signature');
  RAISE EXCEPTION 'Wrong session unexpectedly admitted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $wrong_session$;
RESET ROLE;
SET LOCAL SESSION AUTHORIZATION authenticator;
SET LOCAL ROLE authenticated;
DO $wrong_role$
DECLARE p jsonb:=(current_setting('talaworks.fixture_proofs')::jsonb)->0;
BEGIN
 BEGIN
  PERFORM public.tw_billing_provider_admit_v1(p->>'envelope',p->>'signature');
  RAISE EXCEPTION 'Wrong role unexpectedly admitted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $wrong_role$;
RESET ROLE;
SET LOCAL ROLE anon;
DO $cases$
DECLARE proofs jsonb:=current_setting('talaworks.fixture_proofs')::jsonb;p jsonb;i integer;
BEGIN
 p:=proofs->0;
 IF public.tw_billing_provider_admit_v1(p->>'envelope',p->>'signature') IS DISTINCT FROM true THEN RAISE EXCEPTION 'First admission not allowed'; END IF;
 p:=proofs->1;
 IF public.tw_billing_provider_admit_v1(p->>'envelope',p->>'signature') IS DISTINCT FROM false THEN RAISE EXCEPTION 'Fixed-minute budget not enforced'; END IF;
 FOR i IN 0..5 LOOP
  p:=proofs->i;
  BEGIN
   PERFORM public.tw_billing_provider_admit_v1(p->>'envelope',p->>'signature');
   RAISE EXCEPTION 'Replay or invalid proof unexpectedly accepted: %',i;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
END $cases$;
RESET ROLE;
RESET SESSION AUTHORIZATION;
DO $state$
BEGIN
 IF (SELECT count(*) FROM tw_billing_private.provider_edge_nonce_v1)<>2 THEN RAISE EXCEPTION 'Expected only allowed and rate-denied nonces'; END IF;
 IF (SELECT used FROM tw_billing_private.provider_edge_window_v1 WHERE singleton) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Expected one allowed start'; END IF;
END $state$;
ROLLBACK;
DO $closed$
BEGIN
 IF has_function_privilege('anon','public.tw_billing_provider_admit_v1(text,text)','EXECUTE') OR has_function_privilege('authenticated','public.tw_billing_provider_admit_v1(text,text)','EXECUTE') THEN RAISE EXCEPTION 'Fixture grant escaped rollback'; END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.provider_edge_config_v1) THEN RAISE EXCEPTION 'Fixture key escaped rollback'; END IF;
END $closed$;
\echo F.4 provider admission sequential SQL assertions passed
