-- 13D10J: retire exact legacy direct-storage function grants.
-- No gate, credential, identity, provider, or machine execution changes.
-- Existing canonical owner grants remain intact; no cleanup availability claim.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $retire$
DECLARE e record; legacy_names text[]:=ARRAY['tw_attachment_api_login','tw_attachment_service','tw_attachment_cleanup_login','tw_attachment_cleanup'];
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR current_database()<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate,tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2 IN ACCESS EXCLUSIVE MODE;
 IF (SELECT count(*) FROM pg_roles WHERE rolname=ANY(legacy_names) AND NOT(rolcanlogin OR rolinherit OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication))<>4
 OR EXISTS(SELECT 1 FROM pg_stat_activity WHERE usename=ANY(legacy_names))
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',r.oid,'MEMBER'))
 THEN RAISE EXCEPTION 'Retirement requires inactive legacy and canonical storage';END IF;
 -- Exact inventory of grants found during implementation discovery.
 FOR e IN SELECT v.signature,v.legacy_role,p.oid,p.proowner FROM (VALUES ('tw_identity.attachment_bind_runtime(jsonb)','tw_attachment_service'),
 ('tw_identity.attachment_runtime_preflight(uuid[])','tw_attachment_service'),
 ('tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.record_attachment_stored(uuid,uuid,uuid,text)','tw_attachment_service'),
 ('tw_identity.service_attachment_read_target(uuid,uuid)','tw_attachment_service'),
 ('tw_identity.service_claim_attachment(uuid,uuid,integer)','tw_attachment_service'),
 ('tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)','tw_attachment_service'),
 ('tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])','tw_attachment_service'),
 ('tw_identity.service_file_control(uuid,uuid,uuid[])','tw_attachment_service'),
 ('tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])','tw_attachment_service'),
 ('tw_identity.service_file_form(uuid,uuid,uuid[])','tw_attachment_service'),
 ('tw_identity.service_multipart_begin_work(uuid,uuid,uuid,integer,integer)','tw_attachment_service'),
 ('tw_identity.service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)','tw_attachment_service'),
 ('tw_identity.service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)','tw_attachment_service'),
 ('tw_identity.service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])','tw_attachment_service'),
 ('tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)','tw_attachment_service'),
 ('tw_identity.service_released_output_page(uuid,uuid,integer)','tw_attachment_service'),
 ('tw_identity.service_released_output_target(uuid,uuid)','tw_attachment_service'),
 ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_staff_output_command(uuid,integer,jsonb)','tw_attachment_service'),
 ('tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)','tw_attachment_service'),
 ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_begin_cleanup(uuid,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_recovery_target(uuid,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_cleanup')) v(signature,legacy_role)
 LEFT JOIN pg_proc p ON p.oid=to_regprocedure(v.signature)
 LOOP
  IF e.oid IS NULL OR e.proowner<>(SELECT oid FROM pg_roles WHERE rolname='postgres') OR NOT EXISTS(
   SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
   WHERE p.oid=e.oid AND a.grantee=(SELECT oid FROM pg_roles WHERE rolname=e.legacy_role) AND a.privilege_type='EXECUTE')
  THEN RAISE EXCEPTION 'Legacy ACL changed: %',e.signature;END IF;
 END LOOP;
 IF EXISTS(
 SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a JOIN pg_roles r ON r.oid=a.grantee
 WHERE n.nspname IN ('tw_identity','tw_attachment_http_private','public') AND a.privilege_type='EXECUTE' AND r.rolname=ANY(legacy_names)
 AND NOT EXISTS(SELECT 1 FROM (VALUES ('tw_identity.attachment_bind_runtime(jsonb)','tw_attachment_service'),
 ('tw_identity.attachment_runtime_preflight(uuid[])','tw_attachment_service'),
 ('tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.record_attachment_stored(uuid,uuid,uuid,text)','tw_attachment_service'),
 ('tw_identity.service_attachment_read_target(uuid,uuid)','tw_attachment_service'),
 ('tw_identity.service_claim_attachment(uuid,uuid,integer)','tw_attachment_service'),
 ('tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)','tw_attachment_service'),
 ('tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])','tw_attachment_service'),
 ('tw_identity.service_file_control(uuid,uuid,uuid[])','tw_attachment_service'),
 ('tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])','tw_attachment_service'),
 ('tw_identity.service_file_form(uuid,uuid,uuid[])','tw_attachment_service'),
 ('tw_identity.service_multipart_begin_work(uuid,uuid,uuid,integer,integer)','tw_attachment_service'),
 ('tw_identity.service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)','tw_attachment_service'),
 ('tw_identity.service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)','tw_attachment_service'),
 ('tw_identity.service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])','tw_attachment_service'),
 ('tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)','tw_attachment_service'),
 ('tw_identity.service_released_output_page(uuid,uuid,integer)','tw_attachment_service'),
 ('tw_identity.service_released_output_target(uuid,uuid)','tw_attachment_service'),
 ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)','tw_attachment_service'),
 ('tw_identity.service_staff_output_command(uuid,integer,jsonb)','tw_attachment_service'),
 ('tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)','tw_attachment_service'),
 ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_begin_cleanup(uuid,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_recovery_target(uuid,uuid,text,text)','tw_attachment_cleanup'),
 ('tw_identity.worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_cleanup')) v(signature,legacy_role) WHERE to_regprocedure(v.signature)=p.oid AND v.legacy_role=r.rolname)
 ) THEN RAISE EXCEPTION 'Unreviewed legacy function grant';END IF;
END $retire$;
REVOKE EXECUTE ON FUNCTION tw_identity.attachment_bind_runtime(jsonb),
 tw_identity.attachment_runtime_preflight(uuid[]),
 tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text),
 tw_identity.record_attachment_stored(uuid,uuid,uuid,text),
 tw_identity.service_attachment_read_target(uuid,uuid),
 tw_identity.service_claim_attachment(uuid,uuid,integer),
 tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer),
 tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text),
 tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]),
 tw_identity.service_file_control(uuid,uuid,uuid[]),
 tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]),
 tw_identity.service_file_form(uuid,uuid,uuid[]),
 tw_identity.service_multipart_begin_work(uuid,uuid,uuid,integer,integer),
 tw_identity.service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint),
 tw_identity.service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid),
 tw_identity.service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),
 tw_identity.service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),
 tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]),
 tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text),
 tw_identity.service_released_output_page(uuid,uuid,integer),
 tw_identity.service_released_output_target(uuid,uuid),
 tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),
 tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text),
 tw_identity.service_staff_output_command(uuid,integer,jsonb),
 tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer) FROM tw_attachment_service RESTRICT;
REVOKE EXECUTE ON FUNCTION tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text),
 tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text),
 tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text),
 tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text),
 tw_identity.worker_multipart_begin_cleanup(uuid,uuid,text,text),
 tw_identity.worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text),
 tw_identity.worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),
 tw_identity.worker_multipart_recovery_target(uuid,uuid,text,text),
 tw_identity.worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) FROM tw_attachment_cleanup RESTRICT;
DO $invariants$
BEGIN
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace CROSS JOIN pg_roles r
 WHERE n.nspname IN ('tw_identity','tw_attachment_http_private') AND r.rolname IN ('tw_attachment_api_login','tw_attachment_service','tw_attachment_cleanup_login','tw_attachment_cleanup')
 AND has_function_privilege(r.oid,p.oid,'EXECUTE'))
 THEN RAISE EXCEPTION 'Effective legacy execute remains';END IF;
 IF EXISTS(SELECT 1 FROM (VALUES ('tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'),('tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'),('tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'),('tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'),('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'),('tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)')) v(sig)
 WHERE NOT has_function_privilege('tw_attachment_http_owner',to_regprocedure(v.sig),'EXECUTE'))
 THEN RAISE EXCEPTION 'Canonical grant must be preserved';END IF;
END $invariants$;
