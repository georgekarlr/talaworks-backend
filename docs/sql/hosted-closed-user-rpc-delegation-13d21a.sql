-- 13D21A: prepare narrow owner RPC delegation; all external EXECUTE remains
-- revoked. No signing key, authenticated grant, storage gates or provider call.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
LOCK TABLE tw_identity.data_intake_gate,tw_attachment_http_private.user_storage_proof_key,tw_attachment_http_private.registry IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.user_storage_proof_key)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE enabled)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='tw_attachment_http_owner' AND (rolcanlogin OR rolbypassrls OR rolsuper OR rolinherit OR rolcreaterole OR rolcreatedb))
 OR pg_has_role('authenticated','tw_attachment_http_owner','MEMBER') OR pg_has_role('authenticator','tw_attachment_http_owner','MEMBER')
 OR pg_has_role('authenticator','tw_attachment_http_transfer','MEMBER')
 OR has_schema_privilege('tw_attachment_http_owner','public','CREATE')
 OR EXISTS(SELECT 1 FROM pg_auth_members WHERE roleid='tw_attachment_http_owner'::regrole AND member='postgres'::regrole AND grantor='postgres'::regrole)
 THEN RAISE EXCEPTION 'Inactive restricted-owner foundation required';END IF;
END $guard$;
GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
GRANT CREATE ON SCHEMA public TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_reserve(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_reserve(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_reserve(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_reserve(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_read_target(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_read_target(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_read_target(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_read_target(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_file_control(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_control(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_control(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_file_control(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_file_open(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_open(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_open(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_file_open(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_file_form(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_form(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_form(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_file_form(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_file_create(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_create(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_create(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_file_create(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_file_command(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_command(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_command(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_file_command(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_output_reserve(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_output_reserve(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_output_reserve(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_output_reserve(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_released_output_page(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_released_output_page(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_released_output_page(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_released_output_page(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_released_output_target(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_released_output_target(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_released_output_target(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_released_output_target(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_staff_output_page(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_staff_output_page(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_staff_output_page(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_staff_output_page(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_staff_output_command(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_staff_output_command(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_staff_output_command(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_staff_output_command(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_claim_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_claim_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_claim_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_claim_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_spend_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_spend_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_spend_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_spend_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_observe_single_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_observe_single_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_observe_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_observe_single_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_unknown_single_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_unknown_single_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_unknown_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_unknown_single_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_publish_single_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_publish_single_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_publish_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_publish_single_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_receipt_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_receipt_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_receipt_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_receipt_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_multipart_discover_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_multipart_discover_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_multipart_discover_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_multipart_discover_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_multipart_work_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_multipart_work_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_multipart_work_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_multipart_work_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_multipart_spend_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_multipart_spend_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_multipart_spend_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_multipart_spend_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_observe_multipart_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_observe_multipart_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_observe_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_observe_multipart_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_unknown_multipart_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_unknown_multipart_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_unknown_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_unknown_multipart_v2(text,text) OWNER TO tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION public.tw_user_storage_publish_multipart_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_publish_multipart_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_publish_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_http_owner;
ALTER FUNCTION public.tw_user_storage_publish_multipart_v2(text,text) OWNER TO tw_attachment_http_owner;
REVOKE CREATE ON SCHEMA public FROM tw_attachment_http_owner;
REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;
