-- Read-only catalog audit, not a migration or an authorization test.
-- Expected signatures: reviewed C2/C3/D1/D2 SQL public wrappers.
-- Browser EXECUTE: src/http/rpc-policy.ts and SQL grants.
-- Re-derive when contracts change. Do not execute application functions.
WITH expected(name,args,ret,anon_ok,auth_ok) AS (VALUES
    ('tw_c2_accept_invite','p_invite uuid','jsonb',false,true),
    ('tw_c2_consume_challenge','p_proof text,p_id uuid,p_kid text','boolean',true,false),
    ('tw_c2_create_org','p_name text','jsonb',false,true),
    ('tw_c2_invite','p_org uuid,p_email text,p_create boolean','jsonb',false,true),
    ('tw_c2_invites','','jsonb',false,true),
    ('tw_c2_issue_challenge','p_proof text,p_kid text','jsonb',true,false),
    ('tw_c2_org_detail','p_org uuid','jsonb',false,true),
    ('tw_c2_orgs','','jsonb',false,true),
    ('tw_c2_revoke_member','p_org uuid,p_target uuid','jsonb',false,true),
    ('tw_c2_session','','jsonb',false,true),
    ('tw_c2_version','','text',true,true),
    ('tw_c3_group_directory_command','p_org uuid,p_group uuid,p_revision integer,p_command text,p_target uuid,p_preset text','jsonb',false,true),
    ('tw_c3_group_directory_create','p_org uuid,p_name text,p_key uuid','jsonb',false,true),
    ('tw_c3_group_directory_detail','p_org uuid,p_group uuid','jsonb',false,true),
    ('tw_c3_group_directory_list','p_org uuid','jsonb',false,true),
    ('tw_c3_group_intake_command','p_org uuid,p_group uuid,p_revision integer,p_command text,p_payload jsonb','jsonb',false,true),
    ('tw_c3_group_intake_detail','p_org uuid,p_group uuid','jsonb',false,true),
    ('tw_d1_create_draft','p_org uuid,p_group uuid,p_version integer,p_key uuid','jsonb',false,true),
    ('tw_d1_data_form','p_org uuid,p_group uuid','jsonb',false,true),
    ('tw_d1_draft_command','p_id uuid,p_revision integer,p_command text,p_values jsonb','jsonb',false,true),
    ('tw_d1_intake_control','p_org uuid,p_group uuid','jsonb',false,true),
    ('tw_d1_my_history','p_id uuid','jsonb',false,true),
    ('tw_d1_my_list','','jsonb',false,true),
    ('tw_d1_my_submission','p_id uuid','jsonb',false,true),
    ('tw_d1_publish_rules','p_org uuid,p_group uuid,p_revision integer,p_repeat text','jsonb',false,true),
    ('tw_d1_received','p_org uuid','jsonb',false,true),
    ('tw_d1_set_intake','p_org uuid,p_group uuid,p_revision integer,p_command text,p_confirm boolean','jsonb',false,true),
    ('tw_d1_staff_command','p_org uuid,p_group uuid,p_id uuid,p_revision integer,p_command text,p_reason text','jsonb',false,true),
    ('tw_d1_staff_detail','p_org uuid,p_group uuid,p_id uuid','jsonb',false,true),
    ('tw_d2_attachment_plan','p_org uuid,p_group uuid','jsonb',false,true),
    ('tw_d2_my_attachment_page','p_submission uuid,p_revision integer,p_after uuid,p_limit integer','jsonb',false,true),
    ('tw_d2_my_attachment_status','p_submission uuid','jsonb',false,true),
    ('tw_d2_publish_attachment_rules','p_org uuid,p_group uuid,p_revision integer,p_confirm boolean','jsonb',false,true),
    ('tw_d2_request_attachment_removal','p_submission uuid,p_res uuid,p_revision integer,p_confirm boolean','jsonb',false,true),
    ('tw_d2_save_attachment_plan','p_org uuid,p_group uuid,p_revision integer,p_payload jsonb','jsonb',false,true),
    ('tw_d2_submitted_attachment_page','p_submission uuid,p_after uuid,p_limit integer','jsonb',false,true),
    ('tw_d2_submitted_attachments','p_submission uuid','jsonb',false,true)
), actual AS (
 SELECT e.*,p.oid,p.prosecdef,p.proconfig,p.proretset,
 regexp_replace(pg_get_function_identity_arguments(p.oid), '\s*,\s*', ',', 'g') AS actual_args,
 pg_get_function_result(p.oid) AS actual_ret,
 has_function_privilege('anon',p.oid,'EXECUTE') AS anon_actual,
 has_function_privilege('authenticated',p.oid,'EXECUTE') AS auth_actual,
 EXISTS (SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
         WHERE a.grantee=0 AND a.privilege_type='EXECUTE') AS public_exec
 FROM expected e
 LEFT JOIN pg_namespace n ON n.nspname='public'
 LEFT JOIN pg_proc p ON p.pronamespace=n.oid AND p.proname=e.name AND p.prokind='f'
)
SELECT count(*) AS compared_rows,
 count(*) FILTER (WHERE oid IS NOT NULL AND args=actual_args AND ret=actual_ret AND NOT proretset) AS exact_signature_count,
 count(*) FILTER (WHERE oid IS NOT NULL AND anon_actual=anon_ok AND auth_actual=auth_ok) AS exact_browser_acl_count,
 count(*) FILTER (WHERE oid IS NOT NULL AND NOT prosecdef) AS invoker_count,
 count(*) FILTER (WHERE oid IS NOT NULL AND 'search_path=""'=ANY(proconfig)) AS empty_search_path_count,
 count(*) FILTER (WHERE public_exec) AS public_execute_count,
 coalesce(jsonb_agg(name ORDER BY name) FILTER (WHERE oid IS NULL OR args<>actual_args OR ret<>actual_ret OR proretset),'[]') AS signature_review_names,
 coalesce(jsonb_agg(name ORDER BY name) FILTER (WHERE anon_actual IS DISTINCT FROM anon_ok OR auth_actual IS DISTINCT FROM auth_ok),'[]') AS acl_review_names
FROM actual;

-- Aggregate selected private schema and HTTP machine prerequisites.
-- Not a complete exposure, policy, ownership or authorization audit.
WITH private_rel AS (
 SELECT c.oid,c.relrowsecurity,c.relkind FROM pg_class c
 JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p','v','m')
), machine AS (
 SELECT oid,rolname FROM pg_roles WHERE rolname IN
 ('tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner')
)
SELECT
 (SELECT count(*) FROM private_rel WHERE relkind IN ('r','p')) AS private_tables,
 (SELECT count(*) FROM private_rel WHERE relkind IN ('r','p') AND relrowsecurity) AS private_rls_tables,
 (SELECT count(*) FROM private_rel WHERE has_table_privilege('anon',oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_table_privilege('authenticated',oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) AS browser_relation_grants,
 (SELECT count(*) FROM private_rel WHERE relkind IN ('r','p') AND (has_any_column_privilege('anon',oid,'SELECT,INSERT,UPDATE,REFERENCES') OR has_any_column_privilege('authenticated',oid,'SELECT,INSERT,UPDATE,REFERENCES'))) AS browser_column_grants,
 (SELECT count(*) FROM machine) AS candidate_roles,
 (SELECT count(*) FROM machine WHERE pg_has_role('authenticator',oid,'MEMBER')) AS candidate_authenticator_memberships,
 (SELECT count(*) FROM pg_namespace WHERE nspname='tw_attachment_http_private') AS candidate_schema_count,
 (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname LIKE 'tw_attachment_http\_%' ESCAPE '\') AS candidate_public_rpc_count;
