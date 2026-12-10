-- 13D16A: inactive user-session storage authorization primitive.
-- No Auth account, hook, login, credential seed, public RPC or caller grant.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer'; END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate IN SHARE ROW EXCLUSIVE MODE;
 IF (SELECT count(*) FROM tw_attachment_http_private.registry)<>1 OR NOT EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE purpose='transfer' AND enabled=false)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR pg_has_role('authenticator','tw_attachment_http_transfer','MEMBER') OR pg_has_role('authenticator','tw_attachment_http_cleanup','MEMBER')
 OR has_function_privilege('supabase_auth_admin','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE')
 OR NOT EXISTS(SELECT 1 FROM pg_extension e JOIN pg_namespace n ON n.oid=e.extnamespace WHERE e.extname='pgcrypto' AND n.nspname='extensions')
 THEN RAISE EXCEPTION 'Inactive canonical foundation required'; END IF;
END $preflight$;

CREATE TABLE tw_attachment_http_private.user_storage_proof_key(
 singleton boolean PRIMARY KEY CHECK(singleton),
 key_material bytea NOT NULL CHECK(octet_length(key_material)=32 AND key_material<>decode(repeat('00',32),'hex'))
);
CREATE TABLE tw_attachment_http_private.user_storage_proof_nonce(
 nonce uuid PRIMARY KEY,
 expires_at bigint NOT NULL CHECK(expires_at>0)
);
CREATE INDEX user_storage_proof_nonce_expiry ON tw_attachment_http_private.user_storage_proof_nonce(expires_at,nonce);
ALTER TABLE tw_attachment_http_private.user_storage_proof_key ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_attachment_http_private.user_storage_proof_nonce ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_attachment_http_private.user_storage_proof_key,tw_attachment_http_private.user_storage_proof_nonce FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- A future fixed-operation wrapper must invoke this inside the SAME
-- transaction as its authorized operation, use only the returned envelope,
-- derive actor/session from it, and independently enforce membership,
-- resource scope, lifecycle, RLS and provider evidence.
-- No generic public dispatcher or direct client signing endpoint.
CREATE FUNCTION tw_attachment_http_private.authorize_user_storage_call(p_expected_operation text,p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $proof$
DECLARE
 key_bytes bytea; expected_mac bytea; supplied_mac bytea; delta integer:=0; i integer;
 e jsonb; actor_id uuid; session_id text; proof_nonce uuid; expires bigint; ts bigint;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'iss' IS DISTINCT FROM 'https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
 OR auth.jwt()->'aud' IS DISTINCT FROM '"authenticated"'::jsonb
 OR auth.jwt()->'is_anonymous' IS DISTINCT FROM 'false'::jsonb
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['tw_attachment_http_reserve','tw_attachment_http_read_target','tw_attachment_http_file_control','tw_attachment_http_file_open','tw_attachment_http_file_form','tw_attachment_http_file_create','tw_attachment_http_file_command','tw_attachment_http_output_reserve','tw_attachment_http_released_output_page','tw_attachment_http_released_output_target','tw_attachment_http_staff_output_page','tw_attachment_http_staff_output_command','tw_attachment_http_v2_claim','tw_attachment_http_v2_spend','tw_attachment_http_v2_observe_single','tw_attachment_http_v2_unknown_single','tw_attachment_http_v2_publish_single','tw_attachment_http_v2_receipt','tw_attachment_http_v2_multipart_discover','tw_attachment_http_v2_multipart_work','tw_attachment_http_v2_multipart_spend','tw_attachment_http_v2_multipart_observe','tw_attachment_http_v2_multipart_unknown','tw_attachment_http_v2_multipart_publish'])
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND 16384
 OR p_signature IS NULL OR p_signature!~'^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 actor_id:=tw_identity.actor();
 session_id:=auth.jwt()->>'session_id';
 IF session_id IS NULL OR session_id!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.principals p WHERE p.id=actor_id AND p.state='active')
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry r WHERE r.subject=actor_id)
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 SELECT k.key_material INTO key_bytes FROM tw_attachment_http_private.user_storage_proof_key k WHERE singleton;
 IF key_bytes IS NULL THEN RAISE EXCEPTION 'Storage authorization unavailable' USING errcode='42501';END IF;
 expected_mac:=extensions.hmac(convert_to('talaworks-storage-proof-v1'||chr(10)||p_envelope,'UTF8'),key_bytes,'sha256');
 supplied_mac:=decode(p_signature,'hex');
 FOR i IN 0..31 LOOP
  delta:=delta | (get_byte(expected_mac,i) # get_byte(supplied_mac,i));
 END LOOP;
 IF delta<>0 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 e:=p_envelope::jsonb;
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e) k) IS DISTINCT FROM 'actorId,expiresAt,nonce,operation,payload,sessionId,version'
 OR e->'version' IS DISTINCT FROM '1'::jsonb
 OR e->'actorId' IS DISTINCT FROM to_jsonb(actor_id::text)
 OR e->'sessionId' IS DISTINCT FROM to_jsonb(session_id)
 OR e->'operation' IS DISTINCT FROM to_jsonb(p_expected_operation)
 OR jsonb_typeof(e->'payload') IS DISTINCT FROM 'object'
 OR (e->'payload') ?| ARRAY['p_actor','p_session']
 OR jsonb_typeof(e->'nonce') IS DISTINCT FROM 'string'
 OR e->>'nonce'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR jsonb_typeof(e->'expiresAt') IS DISTINCT FROM 'number'
 OR e->>'expiresAt'!~'^[1-9][0-9]{0,11}$'
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 expires:=(e->>'expiresAt')::bigint; proof_nonce:=(e->>'nonce')::uuid;
 IF expires<=ts OR expires>ts+60 THEN RAISE EXCEPTION 'Storage authorization expired' USING errcode='42501';END IF;
 -- Bounded removal of expired nonces only; no file/attempt/quota release.
 DELETE FROM tw_attachment_http_private.user_storage_proof_nonce n
 WHERE n.nonce IN (SELECT x.nonce FROM tw_attachment_http_private.user_storage_proof_nonce x
 WHERE x.expires_at<=ts ORDER BY x.expires_at,x.nonce LIMIT 64 FOR UPDATE SKIP LOCKED);
 INSERT INTO tw_attachment_http_private.user_storage_proof_nonce(nonce,expires_at) VALUES(proof_nonce,expires) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'Storage authorization replay denied' USING errcode='42501';END IF;
 RETURN e;
END $proof$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.authorize_user_storage_call(text,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
DO $acl$
BEGIN
 IF EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a
 WHERE c.oid IN ('tw_attachment_http_private.user_storage_proof_key'::regclass,'tw_attachment_http_private.user_storage_proof_nonce'::regclass) AND a.grantee<>c.relowner)
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
 WHERE p.oid='tw_attachment_http_private.authorize_user_storage_call(text,text,text)'::regprocedure AND a.grantee<>p.proowner)
 THEN RAISE EXCEPTION 'Unexpected proof object grant'; END IF;
END $acl$;
