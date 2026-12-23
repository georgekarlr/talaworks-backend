-- HOSTED REVIEW PREFLIGHT ONLY. One catalog SELECT, no DDL/DML or RPCs.
-- Does not establish target identity, serving exposure, recovery, or approval.
-- Re-derive expectations if reviewed contracts change. Keep returned digests
-- and catalog observations private. Never use these checks as sole approval.
WITH expected_rpc(name,args,ret,anon_ok,auth_ok) AS (VALUES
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
), expected_dependency(signature) AS (VALUES
 ('auth.jwt()'),
 ('tw_identity.actor()'),
 ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'),
 ('tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'),
 ('tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'),
 ('tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)'),
 ('tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer)'),
 ('tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)'),
 ('tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)'),
 ('tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'),
 ('tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'),
 ('tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'),
 ('tw_identity.multipart_recovery_target(uuid,uuid,text,text)'),
 ('tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'),
 ('tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)'),
 ('tw_identity.physical_binding_matches(uuid,text,text)'),
 ('tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'),
 ('tw_identity.record_output_stored(uuid,uuid,uuid,text)'),
 ('tw_identity.require_staff_output_transfer()'),
 ('tw_identity.runtime_destination_configured(uuid)'),
 ('tw_identity.service_attachment_read_target(uuid,uuid)'),
 ('tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'),
 ('tw_identity.service_claim_attachment(uuid,uuid,integer)'),
 ('tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'),
 ('tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'),
 ('tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'),
 ('tw_identity.service_file_control(uuid,uuid,uuid[])'),
 ('tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'),
 ('tw_identity.service_file_form(uuid,uuid,uuid[])'),
 ('tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'),
 ('tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'),
 ('tw_identity.service_released_output_page(uuid,uuid,integer)'),
 ('tw_identity.service_released_output_target(uuid,uuid)'),
 ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'),
 ('tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'),
 ('tw_identity.service_staff_output_command(uuid,integer,jsonb)'),
 ('tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)')
), expected_guard(signature,result_type) AS (VALUES
 ('tw_identity.attachment_runtime_preflight(uuid[])','boolean'),
 ('tw_identity.require_bound_storage_cleanup(uuid,text,text)','void'),
 ('tw_identity.require_released_output_runtime()','void'),
 ('tw_identity.require_staff_output_runtime()','void')
), expected_column(relation_name,column_name) AS (VALUES
 ('auth.sessions','created_at'),
 ('auth.sessions','id'),
 ('auth.sessions','not_after'),
 ('auth.sessions','user_id'),
 ('auth.users','banned_until'),
 ('auth.users','deleted_at'),
 ('auth.users','email'),
 ('auth.users','email_confirmed_at'),
 ('auth.users','id'),
 ('auth.users','is_anonymous'),
 ('tw_identity.approval_output_drafts','id'),
 ('tw_identity.approval_output_drafts','submission_id'),
 ('tw_identity.approval_output_reservations','attempt_id'),
 ('tw_identity.approval_output_reservations','destination_id'),
 ('tw_identity.approval_output_reservations','draft_id'),
 ('tw_identity.approval_output_reservations','id'),
 ('tw_identity.approval_output_reservations','object_id'),
 ('tw_identity.approval_output_reservations','released_at'),
 ('tw_identity.attachment_reservations','destination_id'),
 ('tw_identity.attachment_reservations','id'),
 ('tw_identity.attachment_reservations','object_id'),
 ('tw_identity.attachment_reservations','submission_id'),
 ('tw_identity.data_intake_gate','attachment_cleanup_enabled'),
 ('tw_identity.data_intake_gate','attachment_planning_enabled'),
 ('tw_identity.data_intake_gate','attachment_reservations_enabled'),
 ('tw_identity.data_intake_gate','attachment_transfers_enabled'),
 ('tw_identity.data_intake_gate','enabled'),
 ('tw_identity.data_intake_gate','file_lifecycle_enabled'),
 ('tw_identity.data_intake_gate','processing_enabled'),
 ('tw_identity.data_intake_gate','singleton'),
 ('tw_identity.multipart_upload_sessions','applicant_reservation_id'),
 ('tw_identity.multipart_upload_sessions','binding_fingerprint'),
 ('tw_identity.multipart_upload_sessions','binding_mode'),
 ('tw_identity.multipart_upload_sessions','destination_id'),
 ('tw_identity.multipart_upload_sessions','id'),
 ('tw_identity.multipart_upload_sessions','object_id'),
 ('tw_identity.multipart_upload_sessions','output_draft_id'),
 ('tw_identity.multipart_upload_sessions','output_reservation_id'),
 ('tw_identity.multipart_upload_sessions','transfer_attempt_id'),
 ('tw_identity.principals','id'),
 ('tw_identity.principals','state')
), proposed_policy(relation_name,policy_name) AS (VALUES
 ('tw_attachment_http_private.registry','http_owner_registry_read'),
 ('auth.users','http_owner_users_read'),
 ('auth.sessions','http_owner_sessions_read'),
 ('tw_identity.principals','http_owner_principals_read'),
 ('tw_identity.attachment_reservations','http_owner_reservations_read'),
 ('tw_identity.data_intake_gate','http_owner_gate_read'),
 ('tw_identity.multipart_upload_sessions','http_owner_multipart_read'),
 ('tw_identity.approval_output_drafts','http_owner_output_draft_read'),
 ('tw_identity.approval_output_reservations','http_owner_output_reservation_read'),
 ('tw_attachment_http_private.registry','http_guard_registry_read'),
 ('auth.users','http_guard_users_read'),
 ('auth.sessions','http_guard_sessions_read'),
 ('tw_identity.principals','http_guard_principals_read'),
 ('tw_attachment_http_private.registry','http_hook_registry_read'),
 ('auth.users','http_hook_users_read'),
 ('tw_identity.principals','http_hook_principals_read')
), proposed_role(role_name) AS (VALUES
 ('tw_attachment_http_transfer'),('tw_attachment_http_cleanup'),
 ('tw_attachment_http_owner'),('tw_attachment_http_cleanup_owner'),
 ('tw_attachment_http_guard_owner'),('tw_attachment_http_hook_owner')
), principal_roles AS (
 SELECT (SELECT oid FROM pg_roles WHERE rolname='anon') AS anon_oid,
        (SELECT oid FROM pg_roles WHERE rolname='authenticated') AS auth_oid,
        (SELECT oid FROM pg_roles WHERE rolname='authenticator') AS authenticator_oid
), rpc_actual AS (
 SELECT e.*,p.oid,p.prosecdef,p.proconfig,p.proretset,
   regexp_replace(pg_get_function_identity_arguments(p.oid), '\s*,\s*', ',', 'g') AS actual_args,
   pg_get_function_result(p.oid) AS actual_ret,
   has_function_privilege(r.anon_oid,p.oid,'EXECUTE') AS anon_actual,
   has_function_privilege(r.auth_oid,p.oid,'EXECUTE') AS auth_actual,
   EXISTS (SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
           WHERE a.grantee=0 AND a.privilege_type='EXECUTE') AS public_exec
 FROM expected_rpc e CROSS JOIN principal_roles r
 LEFT JOIN pg_namespace n ON n.nspname='public'
 LEFT JOIN pg_proc p ON p.pronamespace=n.oid AND p.proname=e.name AND p.prokind='f'
), private_rel AS (
 SELECT c.oid,c.relkind,c.relrowsecurity
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p','v','m','f')
), required_fn AS (
 SELECT signature,to_regprocedure(signature)::oid AS oid FROM expected_dependency
 UNION
 SELECT signature,to_regprocedure(signature)::oid FROM expected_guard
), scoped_function AS (
 SELECT p.oid,n.nspname,p.proname,p.proowner,p.proacl,p.proconfig,p.prosecdef
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE p.oid IN (SELECT oid FROM required_fn UNION SELECT oid FROM rpc_actual)
   AND p.prokind='f'
), fingerprint_rows AS (
 -- Digest of reviewed function definitions and ACL/security metadata only.
 -- Not a semantic equivalence proof, recovery image or authorization token.
 SELECT nspname||'.'||proname||'('||pg_get_function_identity_arguments(oid)||')' AS identity,
        jsonb_build_object(
          'definition',pg_get_functiondef(oid),
          'owner',pg_get_userbyid(proowner),
          'config',proconfig,'definer',prosecdef,
          'acl',coalesce((SELECT jsonb_agg(jsonb_build_array(
               CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END,
               pg_get_userbyid(a.grantor),a.privilege_type,a.is_grantable)
               ORDER BY a.grantee,a.grantor,a.privilege_type,a.is_grantable)
             FROM aclexplode(coalesce(proacl,acldefault('f',proowner))) a),'[]'::jsonb)
        ) AS value
 FROM scoped_function
), checks(name,ok,detail) AS (
 SELECT 'required_roles_exist',anon_oid IS NOT NULL AND auth_oid IS NOT NULL AND authenticator_oid IS NOT NULL,
        'Ordinary API roles must exist' FROM principal_roles
 UNION ALL
 SELECT 'ordinary_rpc_contract',
        count(*)=37 AND count(DISTINCT name)=37 AND coalesce(bool_and(
          oid IS NOT NULL AND actual_args=args AND actual_ret=ret AND NOT proretset
          AND NOT prosecdef AND coalesce('search_path=""'=ANY(proconfig),false)
          AND anon_actual IS NOT DISTINCT FROM anon_ok AND auth_actual IS NOT DISTINCT FROM auth_ok
          AND NOT public_exec),false),
        '37 exact signatures, role grants, invoker mode and empty search path' FROM rpc_actual
 UNION ALL
 SELECT 'canonical_dependencies_present',count(*)=37 AND count(to_regprocedure(signature))=37,
        '37 existing direct signatures; proposed claims helper is checked separately' FROM expected_dependency
 UNION ALL
 SELECT 'canonical_guard_signatures',count(*)=4 AND coalesce(bool_and(
         p.oid IS NOT NULL AND pg_get_function_result(p.oid)=e.result_type AND NOT p.proretset),false),
        'Four replacement candidates require private body/owner review'
 FROM expected_guard e LEFT JOIN pg_proc p ON p.oid=to_regprocedure(e.signature)::oid AND p.prokind='f'
 UNION ALL
 SELECT 'required_columns_present',count(*)=41 AND coalesce(bool_and(a.attnum IS NOT NULL),false),
        'Source-derived existing column names, not type or behavior equivalence'
 FROM expected_column e LEFT JOIN pg_attribute a
   ON a.attrelid=to_regclass(e.relation_name) AND a.attname=e.column_name AND a.attnum>0 AND NOT a.attisdropped
 UNION ALL
 SELECT 'private_relation_boundary',count(*) FILTER (WHERE relkind IN ('r','p'))>0
        AND coalesce(bool_and(CASE WHEN relkind IN ('r','p') THEN relrowsecurity ELSE true END
          AND NOT has_table_privilege(r.anon_oid,p.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
          AND NOT has_table_privilege(r.auth_oid,p.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
          AND NOT has_any_column_privilege(r.anon_oid,p.oid,'SELECT,INSERT,UPDATE,REFERENCES')
          AND NOT has_any_column_privilege(r.auth_oid,p.oid,'SELECT,INSERT,UPDATE,REFERENCES')),false),
        'Selected private relations have no direct ordinary browser privileges'
 FROM private_rel p CROSS JOIN principal_roles r
 UNION ALL
 SELECT 'candidate_roles_absent',NOT EXISTS(SELECT 1 FROM pg_roles p JOIN proposed_role e ON p.rolname=e.role_name),
        'All six proposed caller and owner roles absent for first installation'
 UNION ALL
 SELECT 'candidate_schema_absent',NOT EXISTS(SELECT 1 FROM pg_namespace WHERE nspname='tw_attachment_http_private'),
        'No existing private machine namespace'
 UNION ALL
 SELECT 'candidate_rpc_absent',NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
        WHERE n.nspname='public' AND left(p.proname,19)='tw_attachment_http_'),
        'No existing public machine-prefixed function or overload'
 UNION ALL
 SELECT 'candidate_claims_helper_absent',
        NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
          WHERE n.nspname='tw_identity' AND p.proname='attachment_http_claims_match'),
        'No existing machine claims helper or overload'
 UNION ALL
 SELECT 'candidate_policy_names_absent',NOT EXISTS(SELECT 1 FROM proposed_policy e JOIN pg_policy p
        ON p.polrelid=to_regclass(e.relation_name) AND p.polname=e.policy_name),
        'No collision with the reviewed fixture policy names'
), default_acl_inventory AS (
 SELECT count(*) AS entries,
 count(*) FILTER (WHERE d.defaclnamespace=0) AS global_entries,
 count(*) FILTER (WHERE EXISTS(SELECT 1 FROM aclexplode(d.defaclacl) a
   WHERE a.grantee=0 OR a.grantee IN (SELECT anon_oid FROM principal_roles UNION SELECT auth_oid FROM principal_roles))) AS public_or_browser_entries
 FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace
 WHERE d.defaclnamespace=0 OR n.nspname IN ('public','auth','tw_identity')
)
SELECT jsonb_build_object(
 'catalog_checks', (SELECT jsonb_agg(jsonb_build_object('check',name,'passed',coalesce(ok,false),'detail',detail) ORDER BY name) FROM checks),
 'bounded_catalog_match', (SELECT bool_and(coalesce(ok,false)) FROM checks),
 'function_fingerprint_count', (SELECT count(*) FROM fingerprint_rows),
 'function_snapshot_sha256', (SELECT encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(identity,value) ORDER BY identity),'[]'::jsonb)::text,'UTF8')),'hex') FROM fingerprint_rows),
 'default_acl_inventory', (SELECT to_jsonb(d) FROM default_acl_inventory d),
 'manual_review_required', jsonb_build_array(
    'Exact target and actual Data API exposed schema/function selections',
    'Default privileges for each intended object creator including implicit defaults',
    'Canonical bodies, transitive call graph, relation and policy ownership',
    'Auth hook, ordinary user behavior and actual signed machine identity',
    'Independent backup and verified restore, Worker provenance, B2 cessation and independent witness',
    'Separate migration and activation approvals'),
 'migration_ready',false
) AS preflight_review;
