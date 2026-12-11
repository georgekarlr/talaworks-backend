-- 13D21B: signed request scope discovery; still closed.
-- No key material, external grants, credential storage or activation.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
LOCK TABLE tw_identity.data_intake_gate,tw_attachment_http_private.user_storage_proof_key IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.user_storage_proof_key)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR pg_has_role('authenticator','tw_attachment_http_owner','MEMBER') OR pg_has_role('authenticated','tw_attachment_http_owner','MEMBER')
 OR has_schema_privilege('tw_attachment_http_owner','public','CREATE')
 OR EXISTS(SELECT 1 FROM pg_auth_members WHERE roleid='tw_attachment_http_owner'::regrole AND member='postgres'::regrole AND grantor='postgres'::regrole)
 THEN RAISE EXCEPTION 'Inactive storage authorization required';END IF;
END $guard$;
CREATE OR REPLACE FUNCTION tw_attachment_http_private.authorize_user_storage_call(p_expected_operation text, p_envelope text, p_signature text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 key_bytes bytea; expected_mac bytea; supplied_mac bytea; delta integer:=0; i integer;
 e jsonb; actor_id uuid; session_id text; proof_nonce uuid; expires bigint; ts bigint;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'iss' IS DISTINCT FROM 'https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
 OR auth.jwt()->'aud' IS DISTINCT FROM '"authenticated"'::jsonb
 OR auth.jwt()->'is_anonymous' IS DISTINCT FROM 'false'::jsonb
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['tw_attachment_http_resolve_scope','tw_attachment_http_reserve','tw_attachment_http_read_target','tw_attachment_http_file_control','tw_attachment_http_file_open','tw_attachment_http_file_form','tw_attachment_http_file_create','tw_attachment_http_file_command','tw_attachment_http_output_reserve','tw_attachment_http_released_output_page','tw_attachment_http_released_output_target','tw_attachment_http_staff_output_page','tw_attachment_http_staff_output_command','tw_attachment_http_v2_claim','tw_attachment_http_v2_spend','tw_attachment_http_v2_observe_single','tw_attachment_http_v2_unknown_single','tw_attachment_http_v2_publish_single','tw_attachment_http_v2_receipt','tw_attachment_http_v2_multipart_discover','tw_attachment_http_v2_multipart_work','tw_attachment_http_v2_multipart_spend','tw_attachment_http_v2_multipart_observe','tw_attachment_http_v2_multipart_unknown','tw_attachment_http_v2_multipart_publish'])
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
END $function$
;
-- Fixed lookup only. Private definer needs cross-tenant visibility for
-- exact authorization, but emits only nonsecret binding identifiers
-- after real-user proof and role checks. Domain operations independently
-- recheck scope and current permissions after this discovery.
CREATE FUNCTION tw_attachment_http_private.user_resolve_scope(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $scope$
DECLARE e jsonb;a uuid;o uuid;g uuid;sid uuid;k text;s tw_identity.data_submissions%rowtype;result jsonb;
BEGIN
 e:=tw_attachment_http_private.authorize_user_storage_call('tw_attachment_http_resolve_scope',p_envelope,p_signature);
 a:=(e->>'actorId')::uuid;
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(e->'payload') x) IS DISTINCT FROM 'p_group,p_kind,p_org,p_submission' THEN RAISE EXCEPTION 'Storage scope denied' USING errcode='42501';END IF;
 SELECT q.p_kind,q.p_org,q.p_group,q.p_submission INTO k,o,g,sid FROM jsonb_to_record(e->'payload') AS q(p_kind text,p_org uuid,p_group uuid,p_submission uuid);
 IF k='submission' AND sid IS NOT NULL AND o IS NULL AND g IS NULL THEN
  SELECT * INTO s FROM tw_identity.data_submissions WHERE id=sid;
  IF NOT FOUND OR NOT (s.applicant_id=a OR (s.status='submitted' AND coalesce(tw_identity.data_staff_role(s.org_id,s.group_id,a) IN ('Owner','Manager','Processor','Approver','Viewer'),false))) THEN RAISE EXCEPTION 'Storage scope denied' USING errcode='42501';END IF;
  o:=s.org_id;g:=s.group_id;
 ELSIF k='applicant_group' AND o IS NOT NULL AND g IS NOT NULL AND sid IS NULL THEN
  IF tw_identity.native_applicant_eligible(o,g) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Storage scope denied' USING errcode='42501';END IF;
 ELSIF k='staff_group' AND o IS NOT NULL AND g IS NOT NULL AND sid IS NULL THEN
  IF coalesce(tw_identity.data_staff_role(o,g,a) IN ('Owner','Manager'),false) IS NOT TRUE THEN RAISE EXCEPTION 'Storage scope denied' USING errcode='42501';END IF;
 ELSE RAISE EXCEPTION 'Storage scope denied' USING errcode='42501';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('destinationId',d.id,'mode',d.mode,'fingerprint',coalesce(m.fingerprint,b.fingerprint)) ORDER BY d.id),'[]'::jsonb)
 INTO result FROM (
  SELECT x.* FROM tw_identity.attachment_destinations x WHERE x.org_id=o AND x.group_id=g AND x.enabled AND x.verified_at IS NOT NULL AND tw_identity.runtime_destination_registered(x.id) ORDER BY x.id LIMIT 33
 ) d
 LEFT JOIN tw_identity.managed_destination_bindings m ON m.destination_id=d.id AND d.mode='talaworks_managed'
 LEFT JOIN tw_identity.byos_destination_bindings b ON b.destination_id=d.id AND d.mode='byos';
 IF jsonb_array_length(result) NOT BETWEEN 1 AND 32 OR EXISTS(SELECT 1 FROM jsonb_array_elements(result) x WHERE x->>'fingerprint' IS NULL OR tw_identity.physical_binding_matches((x->>'destinationId')::uuid,x->>'mode',x->>'fingerprint') IS DISTINCT FROM true)
 THEN RAISE EXCEPTION 'Storage scope unavailable' USING errcode='42501';END IF;
 RETURN result;
END $scope$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_resolve_scope(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
GRANT EXECUTE ON FUNCTION tw_attachment_http_private.user_resolve_scope(text,text) TO tw_attachment_http_owner;
GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
GRANT CREATE ON SCHEMA public TO tw_attachment_http_owner;
CREATE FUNCTION public.tw_user_storage_resolve_scope(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN RETURN tw_attachment_http_private.user_resolve_scope(p_envelope,p_signature);END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_resolve_scope(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_resolve_scope(text,text) OWNER TO tw_attachment_http_owner;
REVOKE CREATE ON SCHEMA public FROM tw_attachment_http_owner;
REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;
