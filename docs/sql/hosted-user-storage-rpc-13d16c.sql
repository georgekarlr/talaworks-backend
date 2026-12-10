-- 13D16C: fixed RPC entrypoints, closed until integrated activation.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_identity.data_intake_gate,tw_attachment_http_private.user_storage_proof_key,tw_attachment_http_private.registry IN SHARE ROW EXCLUSIVE MODE;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.user_storage_proof_key)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE enabled)
 OR pg_has_role('authenticated','tw_attachment_http_owner','MEMBER')
 OR pg_has_role('authenticator','tw_attachment_http_transfer','MEMBER')
 THEN RAISE EXCEPTION 'Inactive foundation required';END IF;
END $preflight$;
CREATE FUNCTION public.tw_user_storage_reserve(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_reserve(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_reserve(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_read_target(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_read_target(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_read_target(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_file_control(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_control(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_control(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_file_open(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_open(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_open(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_file_form(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_form(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_form(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_file_create(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_create(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_create(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_file_command(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_file_command(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_file_command(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_output_reserve(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_output_reserve(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_output_reserve(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_released_output_page(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_released_output_page(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_released_output_page(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_released_output_target(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_released_output_target(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_released_output_target(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_staff_output_page(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_staff_output_page(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_staff_output_page(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_staff_output_command(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_staff_output_command(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_staff_output_command(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_claim_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_claim_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_claim_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_spend_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_spend_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_spend_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_observe_single_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_observe_single_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_observe_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_unknown_single_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_unknown_single_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_unknown_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_publish_single_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_publish_single_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_publish_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_receipt_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_receipt_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_receipt_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_multipart_discover_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_multipart_discover_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_multipart_discover_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_multipart_work_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_multipart_work_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_multipart_work_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_multipart_spend_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_multipart_spend_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_multipart_spend_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_observe_multipart_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_observe_multipart_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_observe_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_unknown_multipart_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_unknown_multipart_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_unknown_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
CREATE FUNCTION public.tw_user_storage_publish_multipart_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $fixed$
BEGIN
 RETURN tw_attachment_http_private.user_publish_multipart_v2(p_envelope,p_signature);
END $fixed$;
REVOKE ALL ON FUNCTION public.tw_user_storage_publish_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
DO $acl$
BEGIN
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE n.nspname='public' AND p.proname IN ('tw_user_storage_reserve','tw_user_storage_read_target','tw_user_storage_file_control','tw_user_storage_file_open','tw_user_storage_file_form','tw_user_storage_file_create','tw_user_storage_file_command','tw_user_storage_output_reserve','tw_user_storage_released_output_page','tw_user_storage_released_output_target','tw_user_storage_staff_output_page','tw_user_storage_staff_output_command','tw_user_storage_claim_v2','tw_user_storage_spend_v2','tw_user_storage_observe_single_v2','tw_user_storage_unknown_single_v2','tw_user_storage_publish_single_v2','tw_user_storage_receipt_v2','tw_user_storage_multipart_discover_v2','tw_user_storage_multipart_work_v2','tw_user_storage_multipart_spend_v2','tw_user_storage_observe_multipart_v2','tw_user_storage_unknown_multipart_v2','tw_user_storage_publish_multipart_v2') AND a.grantee<>p.proowner) THEN RAISE EXCEPTION 'Unexpected public wrapper grant';END IF;
END $acl$;
