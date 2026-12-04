-- Read-only metadata audit; does not invoke storage functions or access business rows.
-- Re-run before any proposed HTTP service identity migration.
WITH guarded AS (
 SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS args
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='tw_identity' AND p.prokind='f'
 AND pg_get_functiondef(p.oid) ILIKE '%session_user%'
), roles AS (
 SELECT r.rolname,
   pg_has_role('authenticator',r.oid,'MEMBER') AS api_member,
   r.rolbypassrls AS bypass_rls
 FROM pg_roles r
 WHERE r.rolname IN ('tw_attachment_service','tw_attachment_cleanup')
)
SELECT jsonb_build_object(
 'login_guarded_functions',(SELECT jsonb_agg(to_jsonb(g) ORDER BY g.proname,g.args) FROM guarded g),
 'restricted_roles',(SELECT jsonb_agg(to_jsonb(r) ORDER BY r.rolname) FROM roles r),
 'browser_evidence_grants',(SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='tw_identity' AND p.proname IN ('record_attachment_stored','commit_verified_attachment','service_record_output_stored','service_multipart_record_evidence','worker_multipart_record_cleanup_absent')
 AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE')))
) AS identity_audit;
