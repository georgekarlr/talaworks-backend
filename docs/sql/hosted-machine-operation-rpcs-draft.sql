-- 13D7P: INACTIVE OPERATION RPC REVIEW DRAFT. NEVER APPLY AS-IS.
-- No canonical replacements, caller access, identity, hook or gate changes.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $review$ BEGIN RAISE EXCEPTION '13D7P review draft: not authorized for execution'; END $review$;
DO $installer$ BEGIN IF current_user<>session_user THEN RAISE EXCEPTION 'Installer identity not pinned'; END IF; END $installer$;
LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
CREATE TEMP TABLE binding_expected(relation_name text PRIMARY KEY, columns text[] NOT NULL, policy_name text NOT NULL) ON COMMIT DROP;
INSERT INTO binding_expected VALUES
 ('tw_attachment_http_private.registry',ARRAY['purpose','subject','enabled'],'http_owner_registry_read'),
 ('auth.users',ARRAY['id','email','email_confirmed_at','is_anonymous','banned_until','deleted_at'],'http_owner_users_read'),
 ('auth.sessions',ARRAY['id','user_id','created_at','not_after'],'http_owner_sessions_read'),
 ('tw_identity.principals',ARRAY['id','state'],'http_owner_principals_read'),
 ('tw_identity.attachment_reservations',ARRAY['id','submission_id','destination_id','object_id'],'http_owner_reservations_read'),
 ('tw_identity.data_intake_gate',ARRAY['singleton','enabled','processing_enabled','attachment_planning_enabled','attachment_reservations_enabled','attachment_transfers_enabled','attachment_cleanup_enabled','file_lifecycle_enabled'],'http_owner_gate_read'),
 ('tw_identity.approval_output_drafts',ARRAY['id','submission_id'],'http_owner_output_draft_read'),
 ('tw_identity.approval_output_reservations',ARRAY['id','draft_id','destination_id','attempt_id','object_id','released_at'],'http_owner_output_reservation_read');
DO $verify_bindings$
DECLARE o oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner');
 k oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_cleanup_owner');
 f oid; expected_definer boolean; t record; a record; p record; expected boolean; role_id oid;
BEGIN
 FOR f,expected_definer IN SELECT to_regprocedure(v.signature)::oid,v.definer FROM (VALUES
 ('tw_attachment_http_private.bind_manifest(jsonb,boolean)',false),
 ('tw_attachment_http_private.bind_actor(uuid,uuid)',false),
 ('tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid)',false),
 ('tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid)',false),
 ('tw_attachment_http_private.lifecycle_preflight(uuid[])',true)
 ) v(signature,definer) LOOP
  IF f IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=o
   AND prosecdef=expected_definer AND coalesce('search_path=""'=ANY(proconfig),false))
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND a.grantee<>o)
  THEN RAISE EXCEPTION 'Unexpected binding function security or ACL'; END IF;
 END LOOP;
 FOR role_id IN SELECT unnest(ARRAY[o,k]) LOOP
  IF has_database_privilege(role_id,current_database(),'CREATE') OR EXISTS(
   SELECT 1 FROM pg_namespace WHERE nspname IN ('public','auth','tw_identity','tw_attachment_http_private')
   AND has_schema_privilege(role_id,oid,'CREATE,USAGE WITH GRANT OPTION'))
  THEN RAISE EXCEPTION 'Unexpected owner creation or delegation privilege'; END IF;
  FOR t IN SELECT c.oid,c.relkind,c.relowner FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname IN ('auth','tw_identity','tw_attachment_http_private') AND c.relkind IN ('r','p','v','m','f','S') LOOP
   IF t.relowner=role_id THEN RAISE EXCEPTION 'Unexpected owner relation ownership'; END IF;
   IF t.relkind='S' THEN
    IF has_sequence_privilege(role_id,t.oid,'USAGE,SELECT,UPDATE') THEN RAISE EXCEPTION 'Unexpected sequence privilege'; END IF;
    CONTINUE;
   END IF;
   IF has_table_privilege(role_id,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'Unexpected table-level privilege'; END IF;
   FOR a IN SELECT attnum,attname FROM pg_attribute WHERE attrelid=t.oid AND attnum>0 AND NOT attisdropped LOOP
    expected:=role_id=o AND EXISTS(SELECT 1 FROM binding_expected e WHERE to_regclass(e.relation_name)=t.oid AND a.attname=ANY(e.columns));
    IF has_column_privilege(role_id,t.oid,a.attnum,'SELECT') IS DISTINCT FROM expected
     OR has_column_privilege(role_id,t.oid,a.attnum,'INSERT,UPDATE,REFERENCES,SELECT WITH GRANT OPTION')
    THEN RAISE EXCEPTION 'Unexpected column privilege'; END IF;
   END LOOP;
   FOR p IN SELECT * FROM pg_policy WHERE polrelid=t.oid LOOP
    IF EXISTS(SELECT 1 FROM unnest(p.polroles) target WHERE CASE WHEN target=0 THEN true ELSE pg_has_role(role_id,target,'MEMBER') END)
    AND NOT (role_id=o AND EXISTS(SELECT 1 FROM binding_expected e WHERE to_regclass(e.relation_name)=t.oid AND e.policy_name=p.polname))
    THEN RAISE EXCEPTION 'Unexpected applicable policy'; END IF;
   END LOOP;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM binding_expected e WHERE NOT EXISTS(
  SELECT 1 FROM pg_policy p WHERE p.polrelid=to_regclass(e.relation_name) AND p.polname=e.policy_name
  AND p.polcmd='r' AND p.polpermissive AND p.polroles=ARRAY[o] AND pg_get_expr(p.polqual,p.polrelid)='true' AND p.polwithcheck IS NULL))
 THEN RAISE EXCEPTION 'Missing exact binding read policy'; END IF;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',oid,'MEMBER'))
 THEN RAISE EXCEPTION 'Binding phase must remain inactive'; END IF;
END $verify_bindings$;
CREATE TEMP TABLE operation_expected(signature text PRIMARY KEY,owner_name text,definer boolean,return_type text) ON COMMIT DROP;
INSERT INTO operation_expected VALUES
 ('tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.claim(uuid,uuid,uuid,jsonb,uuid,integer)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_claim(uuid,uuid,uuid,jsonb,uuid,integer)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text)','tw_attachment_http_owner',true,'boolean'),
 ('public.tw_attachment_http_record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text)',NULL,false,'boolean'),
 ('tw_attachment_http_private.commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_read_target(uuid,uuid,uuid,jsonb,uuid)',NULL,false,'jsonb'),
 ('public.tw_attachment_http_transfer_probe()',NULL,false,'boolean'),
 ('public.tw_attachment_http_cleanup_probe()',NULL,false,'boolean'),
 ('tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner',true,'jsonb'),
 ('public.tw_attachment_http_cleanup_applicant_target(uuid,uuid,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_http_cleanup_owner',true,'boolean'),
 ('public.tw_attachment_http_cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)',NULL,false,'boolean'),
 ('tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner',true,'jsonb'),
 ('public.tw_attachment_http_cleanup_output_target(uuid,uuid,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_http_cleanup_owner',true,'boolean'),
 ('public.tw_attachment_http_cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)',NULL,false,'boolean'),
 ('tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_file_open(uuid,uuid,jsonb,uuid,uuid,integer)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_file_form(uuid,uuid,jsonb,uuid,uuid)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_cleanup_begin(uuid,uuid,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_http_cleanup_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_recovery_target(uuid,uuid,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_http_cleanup_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_http_cleanup_owner',true,'jsonb'),
 ('public.tw_attachment_http_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text)','tw_attachment_http_owner',true,'boolean'),
 ('public.tw_attachment_http_output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text)',NULL,false,'boolean'),
 ('tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_released_output_target(uuid,uuid,jsonb,uuid,uuid)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)',NULL,false,'jsonb'),
 ('tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)','tw_attachment_http_owner',true,'jsonb'),
 ('public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)',NULL,false,'jsonb');
CREATE TEMP TABLE operation_dependency(signature text PRIMARY KEY,owner_name text NOT NULL) ON COMMIT DROP;
INSERT INTO operation_dependency VALUES
 ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)','tw_attachment_http_owner'),
 ('tw_identity.service_claim_attachment(uuid,uuid,integer)','tw_attachment_http_owner'),
 ('tw_identity.record_attachment_stored(uuid,uuid,uuid,text)','tw_attachment_http_owner'),
 ('tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_http_owner'),
 ('tw_identity.service_attachment_read_target(uuid,uuid)','tw_attachment_http_owner'),
 ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.service_file_control(uuid,uuid,uuid[])','tw_attachment_http_owner'),
 ('tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])','tw_attachment_http_owner'),
 ('tw_identity.service_file_form(uuid,uuid,uuid[])','tw_attachment_http_owner'),
 ('tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])','tw_attachment_http_owner'),
 ('tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])','tw_attachment_http_owner'),
 ('tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer)','tw_attachment_http_owner'),
 ('tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)','tw_attachment_http_owner'),
 ('tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_http_owner'),
 ('tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)','tw_attachment_http_owner'),
 ('tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)','tw_attachment_http_owner'),
 ('tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.multipart_recovery_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_http_cleanup_owner'),
 ('tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)','tw_attachment_http_owner'),
 ('tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)','tw_attachment_http_owner'),
 ('tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_http_owner'),
 ('tw_identity.record_output_stored(uuid,uuid,uuid,text)','tw_attachment_http_owner'),
 ('tw_identity.service_released_output_page(uuid,uuid,integer)','tw_attachment_http_owner'),
 ('tw_identity.service_released_output_target(uuid,uuid)','tw_attachment_http_owner'),
 ('tw_identity.require_staff_output_transfer()','tw_attachment_http_owner'),
 ('tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)','tw_attachment_http_owner'),
 ('tw_identity.service_staff_output_command(uuid,integer,jsonb)','tw_attachment_http_owner');
DO $preconditions$
BEGIN
 IF (SELECT count(*) FROM operation_expected)<>76 OR (SELECT count(*) FROM operation_dependency)<>33
 OR EXISTS(SELECT 1 FROM operation_expected e WHERE to_regprocedure(e.signature) IS NOT NULL)
 OR EXISTS(SELECT 1 FROM operation_dependency e WHERE to_regprocedure(e.signature) IS NULL)
 OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND left(p.proname,19)='tw_attachment_http_')
 OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='tw_attachment_http_private' AND p.proname IN
  (SELECT split_part(split_part(e.signature,'(',1),'.',2) FROM operation_expected e WHERE e.owner_name IS NOT NULL))
 THEN RAISE EXCEPTION 'Operation conflict or missing dependency'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=to_regclass('tw_identity.multipart_upload_sessions') AND relkind IN ('r','p') AND relrowsecurity)
 OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=to_regclass('tw_identity.multipart_upload_sessions') AND polname='http_owner_multipart_read')
 THEN RAISE EXCEPTION 'Multipart RLS missing or policy conflict'; END IF;
END $preconditions$;
-- Direct grants only. Canonical body and transitive review still required.
GRANT SELECT(id,applicant_reservation_id,output_draft_id,transfer_attempt_id,object_id,destination_id,binding_mode,binding_fingerprint,output_reservation_id) ON tw_identity.multipart_upload_sessions TO tw_attachment_http_owner;
CREATE POLICY http_owner_multipart_read ON tw_identity.multipart_upload_sessions FOR SELECT TO tw_attachment_http_owner USING (true);
GRANT EXECUTE ON FUNCTION tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_claim_attachment(uuid,uuid,integer) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.record_attachment_stored(uuid,uuid,uuid,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_attachment_read_target(uuid,uuid) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_file_control(uuid,uuid,uuid[]) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_file_form(uuid,uuid,uuid[]) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_begin_cleanup(uuid,uuid,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_recovery_target(uuid,uuid,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.record_output_stored(uuid,uuid,uuid,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_released_output_page(uuid,uuid,integer) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_released_output_target(uuid,uuid) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.require_staff_output_transfer() TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.service_staff_output_command(uuid,integer,jsonb) TO tw_attachment_http_owner;

-- transfer
create function tw_attachment_http_private.reserve(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_reserve(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.reserve(p_actor,p_session,p_submission,p_manifest,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256) $f$;

create function tw_attachment_http_private.claim(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_claim_attachment(p_submission,p_res,p_revision);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_claim(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_res uuid,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.claim(p_actor,p_session,p_submission,p_manifest,p_res,p_revision) $f$;

create function tw_attachment_http_private.record_stored(p_submission uuid,p_manifest jsonb,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns boolean
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 
 perform tw_attachment_http_private.require_reservation(p_submission,p_destination,p_res,p_object);
 perform tw_identity.record_attachment_stored(p_res,p_attempt,p_object,p_generation);result:=true;
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_record_stored(p_submission uuid,p_manifest jsonb,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.record_stored(p_submission,p_manifest,p_destination,p_res,p_attempt,p_object,p_generation) $f$;

create function tw_attachment_http_private.commit_verified(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_destination uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 perform tw_attachment_http_private.require_reservation(p_submission,p_destination,p_res,p_object);
 result:=tw_identity.commit_verified_attachment(p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_commit_verified(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_destination uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.commit_verified(p_actor,p_session,p_submission,p_manifest,p_destination,p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime) $f$;

create function tw_attachment_http_private.read_target(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_attachment uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_attachment_read_target(p_submission,p_attachment);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_read_target(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_attachment uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.read_target(p_actor,p_session,p_submission,p_manifest,p_attachment) $f$;

create function public.tw_attachment_http_transfer_probe() returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.machine_ok('transfer') $f$;

create function public.tw_attachment_http_cleanup_probe() returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.machine_ok('cleanup') $f$;

-- cleanup
create function tw_attachment_http_private.cleanup_applicant_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.bound_storage_cleanup_target(p_res,p_destination,p_fingerprint,p_mode);
end $f$;

create function public.tw_attachment_http_cleanup_applicant_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.cleanup_applicant_target(p_res,p_destination,p_fingerprint,p_mode) $f$;

create function tw_attachment_http_private.cleanup_applicant_finish(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns boolean
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 perform tw_identity.finish_bound_storage_cleanup(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode);
 return true;
end $f$;

create function public.tw_attachment_http_cleanup_applicant_finish(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.cleanup_applicant_finish(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode) $f$;

create function tw_attachment_http_private.cleanup_output_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.service_bound_output_cleanup_target(p_res,p_destination,p_fingerprint,p_mode);
end $f$;

create function public.tw_attachment_http_cleanup_output_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.cleanup_output_target(p_res,p_destination,p_fingerprint,p_mode) $f$;

create function tw_attachment_http_private.cleanup_output_finish(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns boolean
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 perform tw_identity.service_finish_bound_output_cleanup(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode);
 return true;
end $f$;

create function public.tw_attachment_http_cleanup_output_finish(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.cleanup_output_finish(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode) $f$;

-- lifecycle
create function tw_attachment_http_private.file_control(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_control(p_org,p_group,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_file_control(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_control(p_actor,p_session,p_manifest,p_org,p_group) $f$;

create function tw_attachment_http_private.file_open(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_open_file_intake(p_org,p_group,p_revision,true,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_file_open(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_open(p_actor,p_session,p_manifest,p_org,p_group,p_revision) $f$;

create function tw_attachment_http_private.file_form(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_form(p_org,p_group,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_file_form(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_form(p_actor,p_session,p_manifest,p_org,p_group) $f$;

create function tw_attachment_http_private.file_create(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_create(p_org,p_group,p_version,p_key,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_file_create(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_create(p_actor,p_session,p_manifest,p_org,p_group,p_version,p_key) $f$;

create function tw_attachment_http_private.file_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_command(p_submission,p_revision,p_command,p_values,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_file_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_command(p_actor,p_session,p_manifest,p_submission,p_revision,p_command,p_values) $f$;

-- multipart
create function tw_attachment_http_private.multipart_begin(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is not null then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 result:=tw_identity.multipart_begin_work(p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_multipart_begin(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_begin(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;

create function tw_attachment_http_private.multipart_work(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is not null then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 result:=tw_identity.multipart_scoped_work(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_kind,p_part,p_offset,p_bytes,p_sha1,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_multipart_work(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_work(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_kind,p_part,p_offset,p_bytes,p_sha1,p_sha256) $f$;

create function tw_attachment_http_private.multipart_record(p_manifest jsonb,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 if not exists(select 1 from tw_identity.multipart_upload_sessions where id=p_session and applicant_reservation_id is not null and output_draft_id is null and transfer_attempt_id=p_attempt and object_id=p_object and destination_id=p_destination and binding_mode=p_mode and binding_fingerprint=p_fingerprint) or not exists(select 1 from jsonb_array_elements(p_manifest) m where m->>'destinationId'=p_destination::text and m->>'mode'=p_mode and m->>'fingerprint'=p_fingerprint) then raise exception 'Multipart evidence denied' using errcode='42501';end if;
 result:=tw_identity.multipart_record_evidence(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_multipart_record(p_manifest jsonb,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_record(p_manifest,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256) $f$;

create function tw_attachment_http_private.multipart_lookup(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is not null then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 result:=tw_identity.multipart_lookup_commit(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_multipart_lookup(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_lookup(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session) $f$;

create function tw_attachment_http_private.multipart_commit(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_generation text,p_bytes bigint,p_sha256 text,p_expires_ms bigint) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is not null then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 result:=tw_identity.multipart_commit_verified(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_generation,p_bytes,p_sha256,p_expires_ms);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_multipart_commit(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_generation text,p_bytes bigint,p_sha256 text,p_expires_ms bigint) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_commit(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_generation,p_bytes,p_sha256,p_expires_ms) $f$;

-- multipart-cleanup
create function tw_attachment_http_private.multipart_cleanup_begin(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_begin_cleanup(p_session,p_destination,p_fingerprint,p_mode);
end $f$;

create function public.tw_attachment_http_multipart_cleanup_begin(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_cleanup_begin(p_session,p_destination,p_fingerprint,p_mode) $f$;

create function tw_attachment_http_private.multipart_cleanup_absent(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_record_cleanup_absent(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind);
end $f$;

create function public.tw_attachment_http_multipart_cleanup_absent(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_cleanup_absent(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind) $f$;

create function tw_attachment_http_private.multipart_recovery_target(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_recovery_target(p_session,p_destination,p_fingerprint,p_mode);
end $f$;

create function public.tw_attachment_http_multipart_recovery_target(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_recovery_target(p_session,p_destination,p_fingerprint,p_mode) $f$;

create function tw_attachment_http_private.multipart_record_recovered(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_record_recovered(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256);
end $f$;

create function public.tw_attachment_http_multipart_record_recovered(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_record_recovered(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256) $f$;

create function tw_attachment_http_private.multipart_release_capacity(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_release_capacity(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind);
end $f$;

create function public.tw_attachment_http_multipart_release_capacity(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_release_capacity(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind) $f$;

-- output-transfer
create function tw_attachment_http_private.output_reserve(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);

 result:=tw_identity.service_reserve_output_attachment(p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_output_reserve(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_reserve(p_actor,p_session,p_manifest,p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256) $f$;

create function tw_attachment_http_private.output_claim(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);

 result:=tw_identity.service_claim_output_attachment(p_submission,p_draft,p_res,p_revision);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_output_claim(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_claim(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_revision) $f$;

create function tw_attachment_http_private.output_commit_verified(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 perform tw_attachment_http_private.require_output_reservation(p_submission,p_draft,p_destination,p_res,p_attempt,p_object);
 result:=tw_identity.service_commit_verified_output(p_submission,p_draft,p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_output_commit_verified(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_commit_verified(p_actor,p_session,p_manifest,p_submission,p_draft,p_destination,p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime) $f$;

create function tw_attachment_http_private.output_record_stored(p_manifest jsonb,p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns boolean
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true);
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_attachment_http_private.require_output_reservation(p_submission,p_draft,p_destination,p_res,p_attempt,p_object);
 perform tw_identity.record_output_stored(p_res,p_attempt,p_object,p_generation);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return true;
end $f$;

create function public.tw_attachment_http_output_record_stored(p_manifest jsonb,p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_record_stored(p_manifest,p_submission,p_draft,p_destination,p_res,p_attempt,p_object,p_generation) $f$;

-- released-output
create function tw_attachment_http_private.released_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_released_output_page(p_submission,p_after,p_limit);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_released_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.released_output_page(p_actor,p_session,p_manifest,p_submission,p_after,p_limit) $f$;

create function tw_attachment_http_private.released_output_target(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_attachment uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_released_output_target(p_submission,p_attachment);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_released_output_target(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_attachment uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.released_output_target(p_actor,p_session,p_manifest,p_submission,p_attachment) $f$;

-- staff-multipart
create function tw_attachment_http_private.staff_multipart_begin(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is null then raise exception 'Staff multipart scope required' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 perform tw_identity.require_staff_output_transfer();
 result:=tw_identity.multipart_begin_work(p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_staff_multipart_begin(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_begin(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;

create function tw_attachment_http_private.staff_multipart_work(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is null then raise exception 'Staff multipart scope required' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 perform tw_identity.require_staff_output_transfer();
 result:=tw_identity.multipart_scoped_work(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_kind,p_part,p_offset,p_bytes,p_sha1,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_staff_multipart_work(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_work(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_kind,p_part,p_offset,p_bytes,p_sha1,p_sha256) $f$;

create function tw_attachment_http_private.staff_multipart_record(p_manifest jsonb,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 if not exists(select 1 from tw_identity.multipart_upload_sessions where id=p_session and applicant_reservation_id is null and output_draft_id is not null and output_reservation_id is not null and transfer_attempt_id=p_attempt and object_id=p_object and destination_id=p_destination and binding_mode=p_mode and binding_fingerprint=p_fingerprint) or not exists(select 1 from jsonb_array_elements(p_manifest) m where m->>'destinationId'=p_destination::text and m->>'mode'=p_mode and m->>'fingerprint'=p_fingerprint) then raise exception 'Multipart evidence denied' using errcode='42501';end if;
 result:=tw_identity.multipart_record_evidence(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_staff_multipart_record(p_manifest jsonb,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_record(p_manifest,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256) $f$;

create function tw_attachment_http_private.staff_multipart_lookup(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is null then raise exception 'Staff multipart scope required' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 perform tw_identity.require_staff_output_transfer();
 result:=tw_identity.multipart_lookup_commit(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_staff_multipart_lookup(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_lookup(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session) $f$;

create function tw_attachment_http_private.staff_multipart_commit(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_generation text,p_bytes bigint,p_sha256 text,p_expires_ms bigint) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is null then raise exception 'Staff multipart scope required' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 perform tw_identity.require_staff_output_transfer();
 result:=tw_identity.multipart_commit_verified(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_generation,p_bytes,p_sha256,p_expires_ms);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_staff_multipart_commit(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_generation text,p_bytes bigint,p_sha256 text,p_expires_ms bigint) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_commit(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_generation,p_bytes,p_sha256,p_expires_ms) $f$;

-- staff-output
create function tw_attachment_http_private.staff_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_revision integer,p_discover boolean,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_staff_output_page(p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_staff_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_revision integer,p_discover boolean,p_after uuid,p_limit integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_output_page(p_actor,p_session,p_manifest,p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit) $f$;

create function tw_attachment_http_private.staff_output_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_command jsonb) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_staff_output_command(p_submission,p_case_revision,p_command);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

create function public.tw_attachment_http_staff_output_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_command jsonb) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_output_command(p_actor,p_session,p_manifest,p_submission,p_case_revision,p_command) $f$;

-- Only private functions receive purpose-specific owners. Public invokers
-- remain installer-owned and not caller-accessible.
GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_owner,tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.claim(uuid,uuid,uuid,jsonb,uuid,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb) OWNER TO tw_attachment_http_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.claim(uuid,uuid,uuid,jsonb,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_claim(uuid,uuid,uuid,jsonb,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_read_target(uuid,uuid,uuid,jsonb,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_transfer_probe() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_cleanup_probe() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_cleanup_applicant_target(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_cleanup_output_target(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_file_open(uuid,uuid,jsonb,uuid,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_file_form(uuid,uuid,jsonb,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_cleanup_begin(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_recovery_target(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_released_output_page(uuid,uuid,jsonb,uuid,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_released_output_target(uuid,uuid,jsonb,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_owner,tw_attachment_http_cleanup_owner;

DO $verify_operations$
DECLARE e record; f oid; o oid; role_id oid; allowed boolean; candidate_roles oid[];
BEGIN
 SELECT array_agg(oid) INTO candidate_roles FROM pg_roles WHERE rolname IN
 ('tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner');
 IF cardinality(candidate_roles) IS DISTINCT FROM 6 THEN RAISE EXCEPTION 'Missing candidate roles'; END IF;
 FOR e IN SELECT * FROM operation_expected LOOP
  f:=to_regprocedure(e.signature);
  SELECT oid INTO o FROM pg_roles WHERE rolname=coalesce(e.owner_name,current_user);
  IF f IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=f AND p.proowner=o
   AND p.prosecdef=e.definer AND pg_get_function_result(p.oid)=e.return_type AND NOT p.proretset
   AND coalesce('search_path=""'=ANY(p.proconfig),false))
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND a.grantee<>o)
  THEN RAISE EXCEPTION 'Unexpected operation signature, owner, security or ACL'; END IF;
  FOREACH role_id IN ARRAY candidate_roles LOOP
   IF has_function_privilege(role_id,f,'EXECUTE') IS DISTINCT FROM (role_id=o)
   THEN RAISE EXCEPTION 'Unexpected effective operation grant'; END IF;
  END LOOP;
 END LOOP;
 FOR e IN SELECT * FROM operation_dependency LOOP
  f:=to_regprocedure(e.signature);
  SELECT oid INTO o FROM pg_roles WHERE rolname=e.owner_name;
  FOREACH role_id IN ARRAY candidate_roles LOOP
   allowed:=role_id=o;
   IF has_function_privilege(role_id,f,'EXECUTE') IS DISTINCT FROM allowed
    OR has_function_privilege(role_id,f,'EXECUTE WITH GRANT OPTION')
   THEN RAISE EXCEPTION 'Unexpected direct canonical dependency grant'; END IF;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',oid,'MEMBER'))
 OR has_function_privilege('supabase_auth_admin','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Operation phase must remain inactive'; END IF;
END $verify_operations$;
INSERT INTO binding_expected VALUES ('tw_identity.multipart_upload_sessions',ARRAY['id','applicant_reservation_id','output_draft_id','transfer_attempt_id','object_id','destination_id','binding_mode','binding_fingerprint','output_reservation_id'],'http_owner_multipart_read');
DO $verify_bindings$
DECLARE o oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner');
 k oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_cleanup_owner');
 f oid; expected_definer boolean; t record; a record; p record; expected boolean; role_id oid;
BEGIN
 FOR f,expected_definer IN SELECT to_regprocedure(v.signature)::oid,v.definer FROM (VALUES
 ('tw_attachment_http_private.bind_manifest(jsonb,boolean)',false),
 ('tw_attachment_http_private.bind_actor(uuid,uuid)',false),
 ('tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid)',false),
 ('tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid)',false),
 ('tw_attachment_http_private.lifecycle_preflight(uuid[])',true)
 ) v(signature,definer) LOOP
  IF f IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=o
   AND prosecdef=expected_definer AND coalesce('search_path=""'=ANY(proconfig),false))
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND a.grantee<>o)
  THEN RAISE EXCEPTION 'Unexpected binding function security or ACL'; END IF;
 END LOOP;
 FOR role_id IN SELECT unnest(ARRAY[o,k]) LOOP
  IF has_database_privilege(role_id,current_database(),'CREATE') OR EXISTS(
   SELECT 1 FROM pg_namespace WHERE nspname IN ('public','auth','tw_identity','tw_attachment_http_private')
   AND has_schema_privilege(role_id,oid,'CREATE,USAGE WITH GRANT OPTION'))
  THEN RAISE EXCEPTION 'Unexpected owner creation or delegation privilege'; END IF;
  FOR t IN SELECT c.oid,c.relkind,c.relowner FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname IN ('auth','tw_identity','tw_attachment_http_private') AND c.relkind IN ('r','p','v','m','f','S') LOOP
   IF t.relowner=role_id THEN RAISE EXCEPTION 'Unexpected owner relation ownership'; END IF;
   IF t.relkind='S' THEN
    IF has_sequence_privilege(role_id,t.oid,'USAGE,SELECT,UPDATE') THEN RAISE EXCEPTION 'Unexpected sequence privilege'; END IF;
    CONTINUE;
   END IF;
   IF has_table_privilege(role_id,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'Unexpected table-level privilege'; END IF;
   FOR a IN SELECT attnum,attname FROM pg_attribute WHERE attrelid=t.oid AND attnum>0 AND NOT attisdropped LOOP
    expected:=role_id=o AND EXISTS(SELECT 1 FROM binding_expected e WHERE to_regclass(e.relation_name)=t.oid AND a.attname=ANY(e.columns));
    IF has_column_privilege(role_id,t.oid,a.attnum,'SELECT') IS DISTINCT FROM expected
     OR has_column_privilege(role_id,t.oid,a.attnum,'INSERT,UPDATE,REFERENCES,SELECT WITH GRANT OPTION')
    THEN RAISE EXCEPTION 'Unexpected column privilege'; END IF;
   END LOOP;
   FOR p IN SELECT * FROM pg_policy WHERE polrelid=t.oid LOOP
    IF EXISTS(SELECT 1 FROM unnest(p.polroles) target WHERE CASE WHEN target=0 THEN true ELSE pg_has_role(role_id,target,'MEMBER') END)
    AND NOT (role_id=o AND EXISTS(SELECT 1 FROM binding_expected e WHERE to_regclass(e.relation_name)=t.oid AND e.policy_name=p.polname))
    THEN RAISE EXCEPTION 'Unexpected applicable policy'; END IF;
   END LOOP;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM binding_expected e WHERE NOT EXISTS(
  SELECT 1 FROM pg_policy p WHERE p.polrelid=to_regclass(e.relation_name) AND p.polname=e.policy_name
  AND p.polcmd='r' AND p.polpermissive AND p.polroles=ARRAY[o] AND pg_get_expr(p.polqual,p.polrelid)='true' AND p.polwithcheck IS NULL))
 THEN RAISE EXCEPTION 'Missing exact binding read policy'; END IF;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',oid,'MEMBER'))
 THEN RAISE EXCEPTION 'Binding phase must remain inactive'; END IF;
END $verify_bindings$;
ROLLBACK;
