-- Source candidate only. Not installed, not granted to authenticated callers.
-- Fixed invoker wrapper for a future reviewed request-owned D3 transport.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_transfer_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR to_regprocedure('tw_attachment_http_private.dispatch_workflow_storage_v1(text,text,text)') IS NULL
 OR to_regprocedure('public.tw_user_workflow_storage_v1(text,text,text)') IS NOT NULL
 THEN RAISE EXCEPTION 'Inactive D3 transport prerequisites required';END IF;
END $guard$;
CREATE FUNCTION public.tw_user_workflow_storage_v1(p_operation text,p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_attachment_http_private.dispatch_workflow_storage_v1(p_operation,p_envelope,p_signature)
$rpc$;
REVOKE ALL ON FUNCTION public.tw_user_workflow_storage_v1(text,text,text)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
-- No delegation or schema grants. Existing private dispatcher remains revoked.
COMMIT;
