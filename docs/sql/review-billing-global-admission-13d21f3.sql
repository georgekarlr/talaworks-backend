-- 13D21F.3 REVIEW ONLY. Requires E.4 private billing proof tables.
-- No grant, key seed, live configuration or installation.
BEGIN;
CREATE TABLE tw_billing_private.billing_edge_window_v1(
 lane text PRIMARY KEY CHECK(lane IN ('status','operation')),
 minute_bucket bigint NOT NULL CHECK(minute_bucket>=0),
 used integer NOT NULL CHECK(used BETWEEN 1 AND 120)
);
ALTER TABLE tw_billing_private.billing_edge_window_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_private.billing_edge_window_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Fixed pre-auth server admission only. Same private billing key, different
-- HMAC domain. No actor, invoice, provider data, IP or payment access here.
-- This is a global start-rate budget, not a remote execution lease.
CREATE FUNCTION public.tw_billing_edge_admit_v1(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $admit$
DECLARE k bytea;m bytea;s bytea;d integer:=0;n integer;e jsonb;ts bigint;expiry bigint;b bigint;lim integer;lane_name text;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'anon'
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND 1024
 OR p_signature IS NULL OR p_signature!~'^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'Billing admission denied' USING errcode='42501';END IF;
 SELECT key_material INTO STRICT k FROM tw_billing_private.billing_proof_key WHERE singleton;
 m:=extensions.hmac(convert_to('talaworks-billing-edge-v1'||chr(10)||p_envelope,'UTF8'),k,'sha256');s:=decode(p_signature,'hex');
 FOR n IN 0..31 LOOP d:=d|(get_byte(m,n)#get_byte(s,n));END LOOP;
 IF d<>0 THEN RAISE EXCEPTION 'Billing admission denied' USING errcode='42501';END IF;
 e:=p_envelope::jsonb;
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Billing admission denied' USING errcode='42501';END IF;
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(e) x) IS DISTINCT FROM 'expiresAt,lane,nonce,version'
 OR e->'version' IS DISTINCT FROM '1'::jsonb OR coalesce(e->>'lane','') NOT IN ('status','operation')
 OR jsonb_typeof(e->'expiresAt') IS DISTINCT FROM 'number' OR coalesce(e->>'expiresAt','')!~'^[1-9][0-9]{0,11}$'
 OR coalesce(e->>'nonce','')!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 THEN RAISE EXCEPTION 'Billing admission denied' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;expiry:=(e->>'expiresAt')::bigint;
 IF expiry<=ts OR expiry>ts+30 THEN RAISE EXCEPTION 'Billing admission expired' USING errcode='42501';END IF;
 DELETE FROM tw_billing_private.billing_proof_nonce n
 WHERE n.nonce IN (SELECT x.nonce FROM tw_billing_private.billing_proof_nonce x WHERE x.expires_at<=ts ORDER BY x.expires_at,x.nonce LIMIT 64 FOR UPDATE SKIP LOCKED);
 INSERT INTO tw_billing_private.billing_proof_nonce(nonce,expires_at) VALUES((e->>'nonce')::uuid,expiry) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing admission replay denied' USING errcode='42501';END IF;
 lane_name:=e->>'lane';lim:=CASE WHEN lane_name='status' THEN 120 ELSE 30 END;b:=ts/60;
 INSERT INTO tw_billing_private.billing_edge_window_v1 AS old(lane,minute_bucket,used) VALUES(lane_name,b,1)
 ON CONFLICT(lane) DO UPDATE SET minute_bucket=excluded.minute_bucket,used=CASE WHEN old.minute_bucket<excluded.minute_bucket THEN 1 ELSE old.used+1 END
 WHERE old.minute_bucket<excluded.minute_bucket OR (old.minute_bucket=excluded.minute_bucket AND old.used<lim);
 RETURN FOUND;
END $admit$;
REVOKE ALL ON FUNCTION public.tw_billing_edge_admit_v1(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
COMMIT;
