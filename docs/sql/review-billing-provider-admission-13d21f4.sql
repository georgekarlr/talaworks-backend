-- F.4 review only; do not install or grant. No key or budget seed.
BEGIN;
CREATE TABLE tw_billing_private.provider_edge_config_v1(
 singleton boolean PRIMARY KEY CHECK(singleton),
 key_material bytea NOT NULL CHECK(octet_length(key_material)=32 AND key_material<>decode(repeat('00',32),'hex')),
 starts_per_minute integer NOT NULL CHECK(starts_per_minute BETWEEN 1 AND 120)
);
CREATE TABLE tw_billing_private.provider_edge_nonce_v1(
 nonce uuid PRIMARY KEY, expires_at bigint NOT NULL CHECK(expires_at>0)
);
CREATE INDEX provider_edge_nonce_expiry_v1 ON tw_billing_private.provider_edge_nonce_v1(expires_at,nonce);
CREATE TABLE tw_billing_private.provider_edge_window_v1(
 singleton boolean PRIMARY KEY CHECK(singleton),
 minute_bucket bigint NOT NULL CHECK(minute_bucket>=0),
 used integer NOT NULL CHECK(used BETWEEN 1 AND 120)
);
ALTER TABLE tw_billing_private.provider_edge_config_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_billing_private.provider_edge_nonce_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_billing_private.provider_edge_window_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_private.provider_edge_config_v1,tw_billing_private.provider_edge_nonce_v1,tw_billing_private.provider_edge_window_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Fixed anonymous Data API wrapper, inaccessible until separate review/grant.
-- HMAC proves an authenticated-event admission request from the server, not
-- provider identity to SQL or settlement authority. Dedicated key and nonce.
CREATE FUNCTION public.tw_billing_provider_admit_v1(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' SET lock_timeout='3s' AS $admit$
DECLARE k bytea;locked_key bytea;lim integer;allowed boolean;m bytea;s bytea;d integer:=0;n integer;e jsonb;ts bigint;expiry bigint;b bigint;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'anon'
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND 1024
 OR p_signature IS NULL OR p_signature!~'^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'Provider admission denied' USING errcode='42501';END IF;
 SELECT key_material,starts_per_minute INTO STRICT k,lim FROM tw_billing_private.provider_edge_config_v1 WHERE singleton;
 m:=extensions.hmac(convert_to('talaworks-billing-provider-admission-v1'||chr(10)||p_envelope,'UTF8'),k,'sha256');s:=decode(p_signature,'hex');
 FOR n IN 0..31 LOOP d:=d|(get_byte(m,n)#get_byte(s,n));END LOOP;
 IF d<>0 THEN RAISE EXCEPTION 'Provider admission denied' USING errcode='42501';END IF;
 e:=p_envelope::jsonb;
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Provider admission denied' USING errcode='42501';END IF;
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(e) x) IS DISTINCT FROM 'expiresAt,nonce,version'
 OR e->'version' IS DISTINCT FROM '1'::jsonb
 OR jsonb_typeof(e->'expiresAt') IS DISTINCT FROM 'number' OR coalesce(e->>'expiresAt','')!~'^[1-9][0-9]{0,11}$'
 OR coalesce(e->>'nonce','')!~'^[a-f0-9]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 THEN RAISE EXCEPTION 'Provider admission denied' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;expiry:=(e->>'expiresAt')::bigint;
 IF expiry<=ts OR expiry>ts+30 THEN RAISE EXCEPTION 'Provider admission expired' USING errcode='42501';END IF;
 -- Verify the proof before taking the dedicated config-row lock. This
 -- serializes authenticated provider starts and protects the selected key
 -- and budget against concurrent configuration changes. No user lane lock.
 SELECT key_material,starts_per_minute INTO STRICT locked_key,lim
 FROM tw_billing_private.provider_edge_config_v1 WHERE singleton FOR UPDATE;
 IF locked_key IS DISTINCT FROM k THEN RAISE EXCEPTION 'Provider admission key changed' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF expiry<=ts OR expiry>ts+30 THEN RAISE EXCEPTION 'Provider admission expired' USING errcode='42501';END IF;
 DELETE FROM tw_billing_private.provider_edge_nonce_v1 n
 WHERE n.nonce IN (SELECT x.nonce FROM tw_billing_private.provider_edge_nonce_v1 x WHERE x.expires_at<=ts ORDER BY x.expires_at,x.nonce LIMIT 64 FOR UPDATE SKIP LOCKED);
 INSERT INTO tw_billing_private.provider_edge_nonce_v1(nonce,expires_at) VALUES((e->>'nonce')::uuid,expiry) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'Provider admission replay denied' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF expiry<=ts OR expiry>ts+30 THEN RAISE EXCEPTION 'Provider admission expired' USING errcode='42501';END IF;
 b:=ts/60;
 INSERT INTO tw_billing_private.provider_edge_window_v1 AS old(singleton,minute_bucket,used) VALUES(true,b,1)
 ON CONFLICT(singleton) DO UPDATE SET minute_bucket=excluded.minute_bucket,used=CASE WHEN old.minute_bucket<excluded.minute_bucket THEN 1 ELSE old.used+1 END
 WHERE old.minute_bucket<excluded.minute_bucket OR (old.minute_bucket=excluded.minute_bucket AND old.used<lim);
 allowed:=FOUND;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF expiry<=ts OR expiry>ts+30 THEN RAISE EXCEPTION 'Provider admission expired' USING errcode='42501';END IF;
 IF ts/60<>b THEN RAISE EXCEPTION 'Provider admission window changed' USING errcode='40001';END IF;
 RETURN allowed;
END $admit$;
REVOKE ALL ON FUNCTION public.tw_billing_provider_admit_v1(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
COMMIT;
