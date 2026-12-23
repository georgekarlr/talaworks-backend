-- 13D20F: atomic evidence-based finalization. Closed administrative
-- boundary only. No deletion performed, public RPC/grant, or gate activation.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.storage_removal_jobs_v3,tw_identity.storage_attempts_v2,tw_identity.attachment_reservations,tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Inactive empty removal ledger required';END IF;
END $guard$;
CREATE OR REPLACE FUNCTION tw_identity.database_quota_scope_v1(p_table text, p_row jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE o uuid;
BEGIN
 IF p_row IS NULL OR jsonb_typeof(p_row)<>'object' THEN RAISE EXCEPTION 'Invalid quota row' USING errcode='23514';END IF;
 CASE
 WHEN p_table='organizations' THEN o:=(p_row->>'id')::uuid;
 WHEN p_table IN ('approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','audit','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','memberships') THEN o:=(p_row->>'org_id')::uuid;
 WHEN p_table IN ('approval_output_drafts','approval_output_releases','data_case_events','data_case_workflow','multipart_upload_sessions','storage_attempts_v2') THEN
  SELECT s.org_id INTO o FROM tw_identity.data_submissions s WHERE s.id=(p_row->>'submission_id')::uuid;
 WHEN p_table IN ('byos_destination_bindings','managed_destination_bindings','storage_destination_budget_v2','storage_object_identity_v2') THEN
  SELECT d.org_id INTO o FROM tw_identity.attachment_destinations d WHERE d.id=(p_row->>'destination_id')::uuid;
 WHEN p_table IN ('attachment_transfer_attempts','committed_attachments') THEN
  SELECT r.org_id INTO o FROM tw_identity.attachment_reservations r WHERE r.id=(p_row->>'reservation_id')::uuid;
 WHEN p_table IN ('storage_dispatch_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3') THEN
  SELECT s.org_id INTO o FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id WHERE a.attempt_id=(p_row->>'attempt_id')::uuid;
 WHEN p_table='approval_output_reservations' THEN
  SELECT s.org_id INTO o FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE d.id=(p_row->>'draft_id')::uuid;
 WHEN p_table='multipart_upload_parts' THEN
  SELECT s.org_id INTO o FROM tw_identity.multipart_upload_sessions m JOIN tw_identity.data_submissions s ON s.id=m.submission_id WHERE m.id=(p_row->>'session_id')::uuid;
 ELSE RAISE EXCEPTION 'Unmapped quota relation' USING errcode='23514';
 END CASE;
 IF o IS NULL AND NOT (p_table='audit' AND p_row ? 'org_id' AND p_row->'org_id'='null'::jsonb) THEN RAISE EXCEPTION 'Missing quota organization' USING errcode='23514';END IF;
 RETURN o;
END $function$
;
CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO, YMD'
AS $function$
DECLARE before_row jsonb;after_row jsonb;old_org uuid;new_org uuid;org uuid;delta bigint;aid uuid;remaining bigint;allocated bigint:=0;consumed bigint:=0;released bigint:=0;sid uuid;case_reserve boolean:=false;case_finish boolean:=false;aux_attempt uuid;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
 -- Organization deletion is governed by existing domain foreign keys and
 -- authorization. Its quota row is removed by the FK; do not recreate it.
 IF TG_TABLE_NAME='organizations' AND TG_OP='DELETE' THEN RETURN NULL;END IF;
 IF TG_OP IN ('UPDATE','DELETE') THEN before_row:=to_jsonb(OLD);old_org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,before_row);END IF;
 IF TG_OP IN ('INSERT','UPDATE') THEN after_row:=to_jsonb(NEW);new_org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,after_row);END IF;
 IF TG_OP='UPDATE' AND old_org IS DISTINCT FROM new_org THEN RAISE EXCEPTION 'Organization quota scope cannot change' USING errcode='23514';END IF;
 org:=coalesce(new_org,old_org);
 IF org IS NULL THEN RETURN NULL;END IF;
 delta:=coalesce(tw_identity.database_quota_row_bytes_v1(after_row),0)-coalesce(tw_identity.database_quota_row_bytes_v1(before_row),0);
 IF TG_TABLE_NAME='organizations' AND TG_OP='INSERT' THEN INSERT INTO tw_identity.organization_database_quota_v1(org_id) VALUES(org);END IF;
 -- Canonical attempt and dispatch rows draw down their own durable completion
 -- reserve. Other lifecycle rows still need explicit integration before hard
 -- enforcement can be enabled. Do not release unknown work on timeout.
 IF TG_TABLE_NAME IN ('storage_attempts_v2','storage_dispatch_v2') THEN
  aid:=coalesce((after_row->>'attempt_id')::uuid,(before_row->>'attempt_id')::uuid);
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organization quota unavailable' USING errcode='23514';END IF;
  IF TG_TABLE_NAME='storage_attempts_v2' AND TG_OP='INSERT' THEN
   allocated:=65536::bigint+4096::bigint*(CASE WHEN after_row->>'transfer_kind'='multipart' THEN (after_row->>'part_count')::bigint+2 ELSE 1 END);
   IF allocated NOT BETWEEN 69632 AND 41033728 THEN RAISE EXCEPTION 'Invalid completion reserve geometry' USING errcode='23514';END IF;
   INSERT INTO tw_identity.database_attempt_completion_v1(attempt_id,org_id,initial_bytes,remaining_bytes) VALUES(aid,org,allocated,allocated);
  END IF;
  SELECT remaining_bytes INTO STRICT remaining FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aid AND org_id=org FOR UPDATE;
  consumed:=least(greatest(delta,0),remaining);
  IF TG_TABLE_NAME='storage_attempts_v2' AND TG_OP='UPDATE' AND before_row->>'published_at' IS NULL AND after_row->>'published_at' IS NOT NULL THEN
   released:=remaining-consumed;
  END IF;
  UPDATE tw_identity.database_attempt_completion_v1 SET remaining_bytes=remaining-consumed-released WHERE attempt_id=aid;
 END IF;
 -- Attribute exact auxiliary receipt rows to the original canonical attempt.
 -- Claim creation occurs before the canonical attempt row, so that initial
 -- charge is ordinary admission; only post-claim growth can consume its hold.
 IF TG_TABLE_NAME='attachment_transfer_attempts' AND TG_OP='UPDATE' THEN
  IF before_row->>'state' IS DISTINCT FROM after_row->>'state' OR before_row->>'generation' IS DISTINCT FROM after_row->>'generation' THEN
   SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
    WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.applicant_reservation_id=(after_row->>'reservation_id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
  END IF;
 ELSIF TG_TABLE_NAME='committed_attachments' AND TG_OP='INSERT' THEN
  SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
   WHERE a.applicant_reservation_id=(after_row->>'reservation_id')::uuid AND a.phase='stored' AND a.published_at IS NULL AND a.cleaned_at IS NULL;
 ELSIF TG_TABLE_NAME='approval_output_reservations' AND TG_OP='UPDATE' THEN
  IF (before_row->>'generation' IS NULL AND after_row->>'generation' IS NOT NULL)
   OR (before_row->>'committed_at' IS NULL AND after_row->>'committed_at' IS NOT NULL) THEN
   SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
    WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.output_reservation_id=(after_row->>'id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
  END IF;
 ELSIF TG_TABLE_NAME='storage_recovery_jobs_v2' AND TG_OP IN ('INSERT','UPDATE') THEN
  SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
   WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
 END IF;
 IF aux_attempt IS NOT NULL AND delta>0 THEN
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  SELECT remaining_bytes INTO STRICT remaining FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aux_attempt AND org_id=org FOR UPDATE;
  consumed:=least(delta,remaining);
  UPDATE tw_identity.database_attempt_completion_v1 SET remaining_bytes=remaining-consumed WHERE attempt_id=aux_attempt;
 END IF;
 -- Case reserves are deliberately separate from provider attempt reserves.
 -- Metadata edits, new attachments, form edits and unrelated audit events
 -- cannot draw down a case's completion budget.
 IF TG_TABLE_NAME='data_submissions' THEN
  sid:=coalesce((after_row->>'id')::uuid,(before_row->>'id')::uuid);
  IF TG_OP='INSERT' THEN
   IF after_row->>'status'='draft' THEN
    allocated:=32768;
    PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
    INSERT INTO tw_identity.database_case_completion_v1(submission_id,org_id,initial_bytes,remaining_bytes) VALUES(sid,org,allocated,allocated);
   END IF;
  ELSIF TG_OP='UPDATE' AND before_row->>'status'='draft' AND after_row->>'status' IN ('submitted','discarded') THEN
   case_reserve:=true;
  END IF;
 ELSIF TG_TABLE_NAME IN ('data_case_events','data_case_workflow') THEN
  sid:=coalesce((after_row->>'submission_id')::uuid,(before_row->>'submission_id')::uuid);
  case_reserve:=true;
 ELSIF TG_TABLE_NAME='audit' AND TG_OP='INSERT' AND after_row->>'event' IN ('data_submission_received','data_draft_discarded','data_case_start_review','data_case_approve','data_case_reject','data_case_close') THEN
  sid:=(after_row->>'target_id')::uuid;
  case_reserve:=true;
  case_finish:=after_row->>'event' IN ('data_draft_discarded','data_case_close');
 END IF;
 IF case_reserve THEN
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  SELECT remaining_bytes INTO remaining FROM tw_identity.database_case_completion_v1 WHERE submission_id=sid AND org_id=org FOR UPDATE;
  IF FOUND THEN
   consumed:=least(greatest(delta,0),remaining);
   IF case_finish THEN released:=remaining-consumed;END IF;
   UPDATE tw_identity.database_case_completion_v1 SET remaining_bytes=remaining-consumed-released WHERE submission_id=sid;
  ELSIF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND enforcement_enabled) THEN
   RAISE EXCEPTION 'Case completion reserve unavailable' USING errcode='23514';
  END IF;
 END IF;
 IF delta=0 AND allocated=0 AND consumed=0 AND released=0 THEN RETURN NULL;END IF;
 UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=q.used_bytes+delta,reserved_bytes=q.reserved_bytes+allocated-consumed-released
 WHERE q.org_id=org AND q.used_bytes+delta>=0
 AND q.reserved_bytes+allocated-consumed-released>=0
 AND (delta+allocated-consumed-released<=0 OR NOT q.enforcement_enabled OR (q.limit_bytes IS NOT NULL AND q.used_bytes+q.reserved_bytes+delta+allocated-consumed-released<=q.limit_bytes));
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Organization database capacity unavailable' USING errcode='23514';
 END IF;
 RETURN NULL;
END $function$
;
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.storage_removal_jobs_v3 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
-- Canonical evidence binds the exact durable spend to the same provider
-- identity used by the server-only adapter. The digest is an integrity
-- correlation value, NOT authentication or proof of external absence.
-- All string fields below have existing UUID/opaque/hex constraints, so
-- removing JSONB array separator spaces matches JSON.stringify exactly.
CREATE FUNCTION tw_identity.removal_observation_digest_v3(p_job uuid,p_dispatch uuid,p_attempt uuid,p_destination uuid,p_fingerprint text,p_object uuid,p_generation text,p_bytes bigint)
RETURNS text LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path='' AS $digest$
 SELECT encode(extensions.digest(convert_to(replace(jsonb_build_array('tw-removal-observed-v3',p_job,p_dispatch,p_attempt,p_destination,p_fingerprint,p_object,p_generation,p_bytes)::text,', ',','),'UTF8'),'sha256'),'hex')
$digest$;
CREATE FUNCTION tw_identity.removal_attempt_finalization_allowed_v3(p_old tw_identity.storage_attempts_v2,p_new tw_identity.storage_attempts_v2)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
 SELECT coalesce(
 session_user='postgres' AND current_user='postgres'
 AND p_old.applicant_reservation_id IS NOT NULL AND p_old.phase='stored'
 AND p_old.published_at IS NOT NULL AND p_old.recovery_frozen_at IS NULL AND p_old.cleaned_at IS NULL
 AND p_new.cleaned_at IS NOT NULL AND p_new.recovery_frozen_at=p_new.cleaned_at
 AND (to_jsonb(p_new)-ARRAY['recovery_frozen_at','cleaned_at','reservation_kind','reservation_key'])
 IS NOT DISTINCT FROM (to_jsonb(p_old)-ARRAY['recovery_frozen_at','cleaned_at','reservation_kind','reservation_key'])
 AND EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 j JOIN tw_identity.attachment_reservations r ON r.id=j.reservation_id
  WHERE j.attempt_id=p_old.attempt_id AND j.reservation_id=p_old.applicant_reservation_id AND j.state='observed'
  AND j.observed_at=p_new.cleaned_at AND j.observation_digest=tw_identity.removal_observation_digest_v3(j.job_id,j.dispatch_id,p_old.attempt_id,p_old.destination_id,p_old.fingerprint,p_old.object_id,p_old.generation,p_old.expected_bytes)
  AND r.org_id=j.org_id AND r.cleanup_key=j.job_id AND r.cleanup_requested_at IS NOT NULL AND r.released_at IS NULL
  AND r.object_id=p_old.object_id AND r.destination_id=p_old.destination_id AND r.submission_id=p_old.submission_id),false)
$f$;
CREATE FUNCTION tw_identity.removal_reservation_finalization_allowed_v3(p_res uuid,p_old jsonb,p_new jsonb)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
 SELECT coalesce(session_user='postgres' AND current_user='postgres'
 AND p_old->>'released_at' IS NULL AND p_new->>'released_at' IS NOT NULL AND p_new->>'release_reason'='verified_absent'
 AND (p_new-ARRAY['released_at','release_reason']) IS NOT DISTINCT FROM (p_old-ARRAY['released_at','release_reason'])
 AND EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.storage_removal_jobs_v3 j ON j.attempt_id=a.attempt_id
  JOIN tw_identity.data_submissions s ON s.id=a.submission_id
  WHERE a.applicant_reservation_id=p_res AND j.reservation_id=p_res AND j.job_id=(p_old->>'cleanup_key')::uuid
  AND j.org_id=(p_old->>'org_id')::uuid AND j.state='observed' AND a.cleaned_at=j.observed_at AND a.recovery_frozen_at=a.cleaned_at
  AND a.cleaned_at=(p_new->>'released_at')::timestamptz AND a.published_at IS NOT NULL AND a.phase='stored'
  AND a.object_id=(p_old->>'object_id')::uuid AND a.destination_id=(p_old->>'destination_id')::uuid
  AND s.id=(p_old->>'submission_id')::uuid AND s.org_id=j.org_id AND s.status='draft'
  AND j.observation_digest=tw_identity.removal_observation_digest_v3(j.job_id,j.dispatch_id,a.attempt_id,a.destination_id,a.fingerprint,a.object_id,a.generation,a.expected_bytes)),false)
$f$;
REVOKE ALL ON FUNCTION tw_identity.removal_observation_digest_v3(uuid,uuid,uuid,uuid,text,uuid,text,bigint),tw_identity.removal_attempt_finalization_allowed_v3(tw_identity.storage_attempts_v2,tw_identity.storage_attempts_v2),tw_identity.removal_reservation_finalization_allowed_v3(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE OR REPLACE FUNCTION tw_identity.storage_guard_attempt_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF tg_op='INSERT' THEN
  IF new.phase<>'reserved' OR new.generation IS NOT NULL OR new.provider_session IS NOT NULL OR new.published_at IS NOT NULL OR new.publication_receipt IS NOT NULL OR new.recovery_frozen_at IS NOT NULL OR new.cleaned_at IS NOT NULL
  THEN RAISE EXCEPTION 'Attempt initial state denied' USING errcode='40001';END IF;
  RETURN new;
 END IF;
 IF (new.attempt_id,new.applicant_reservation_id,new.output_reservation_id,new.output_draft_id,new.submission_id,new.actor_id,new.session_id,new.destination_id,new.fingerprint,new.mode,new.object_id,new.slot_id,new.draft_revision,new.case_revision,new.expected_bytes,new.expected_sha256,new.expected_mime,new.transfer_kind,new.part_bytes,new.part_count,new.created_at,new.expires_at)
 IS DISTINCT FROM
 (old.attempt_id,old.applicant_reservation_id,old.output_reservation_id,old.output_draft_id,old.submission_id,old.actor_id,old.session_id,old.destination_id,old.fingerprint,old.mode,old.object_id,old.slot_id,old.draft_revision,old.case_revision,old.expected_bytes,old.expected_sha256,old.expected_mime,old.transfer_kind,old.part_bytes,old.part_count,old.created_at,old.expires_at)
 OR (old.generation IS NOT NULL AND new.generation IS DISTINCT FROM old.generation)
 OR (old.provider_session IS NOT NULL AND new.provider_session IS DISTINCT FROM old.provider_session)
 OR (old.phase IN ('uncertain','stored') AND new.phase IS DISTINCT FROM old.phase)
 OR (old.phase='executing' AND new.phase='reserved')
 OR (old.published_at IS NOT NULL AND (new.published_at,new.publication_receipt) IS DISTINCT FROM (old.published_at,old.publication_receipt))
 OR (new.cleaned_at IS DISTINCT FROM old.cleaned_at AND NOT tw_identity.removal_attempt_finalization_allowed_v3(old,new))
 OR (old.published_at IS NOT NULL AND new.recovery_frozen_at IS DISTINCT FROM old.recovery_frozen_at AND NOT tw_identity.removal_attempt_finalization_allowed_v3(old,new))
 OR (old.recovery_frozen_at IS NOT NULL AND (to_jsonb(new)-ARRAY['reservation_kind','reservation_key']) IS DISTINCT FROM (to_jsonb(old)-ARRAY['reservation_kind','reservation_key']))
 THEN RAISE EXCEPTION 'Attempt history immutable' USING errcode='40001';END IF;
 RETURN new;
END $function$
;
CREATE OR REPLACE FUNCTION tw_identity.storage_retain_attempt_charge_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF tg_op='UPDATE' THEN
  IF new.released_at IS NOT DISTINCT FROM old.released_at THEN RETURN new;END IF;
 END IF;
 IF tg_table_schema<>'tw_identity' OR tg_table_name NOT IN ('attachment_reservations','approval_output_reservations') THEN RAISE EXCEPTION 'Unexpected retention trigger';END IF;
 -- Only the exact atomic finalization can release a previously attempted
 -- applicant file. Preserve the historic reservation/attempt/receipt rows.
 IF tg_op='UPDATE' AND tg_table_name='attachment_reservations'
 AND old.released_at IS NULL AND new.released_at IS NOT NULL
 THEN
  IF tw_identity.removal_reservation_finalization_allowed_v3(old.id,to_jsonb(old),to_jsonb(new)) THEN RETURN new;END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a WHERE (tg_table_name='attachment_reservations' AND a.applicant_reservation_id=old.id) OR (tg_table_name='approval_output_reservations' AND a.output_reservation_id=old.id) OR a.object_id=old.object_id)
 THEN RAISE EXCEPTION 'Attempted reservation capacity retained' USING errcode='40001';END IF;
 IF tg_op='DELETE' THEN RETURN old;END IF;RETURN new;
END $function$
;
CREATE OR REPLACE FUNCTION tw_identity.removal_target_v3(p_res uuid, p_pending boolean)
 RETURNS tw_identity.storage_attempts_v2
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE r tw_identity.attachment_reservations%rowtype;s tw_identity.data_submissions%rowtype;a tw_identity.storage_attempts_v2%rowtype;
BEGIN
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=p_res;
 PERFORM 1 FROM tw_identity.organizations WHERE id=r.org_id AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.groups WHERE org_id=r.org_id AND id=r.group_id FOR UPDATE;
 SELECT * INTO STRICT s FROM tw_identity.data_submissions WHERE id=r.submission_id AND org_id=r.org_id AND group_id=r.group_id AND applicant_id=r.applicant_id AND status='draft' FOR UPDATE;
 PERFORM 1 FROM tw_identity.attachment_destinations WHERE id=r.destination_id AND org_id=r.org_id AND group_id=r.group_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=p_res FOR UPDATE;
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE applicant_reservation_id=r.id FOR UPDATE;
 IF r.released_at IS NOT NULL OR (p_pending IS DISTINCT FROM (r.cleanup_requested_at IS NOT NULL))
 OR a.submission_id<>r.submission_id OR a.actor_id<>r.applicant_id OR a.destination_id<>r.destination_id OR a.object_id<>r.object_id
 OR a.phase<>'stored' OR a.published_at IS NULL OR a.generation IS NULL OR a.recovery_frozen_at IS NOT NULL OR a.cleaned_at IS NOT NULL
 OR (a.expected_bytes,a.expected_sha256,a.expected_mime) IS DISTINCT FROM (r.expected_bytes,r.expected_sha256,r.expected_mime)
 OR tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) IS DISTINCT FROM true
 OR EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions m WHERE m.object_id=a.object_id OR m.applicant_reservation_id=r.id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_transfer_attempts t JOIN tw_identity.committed_attachments c ON c.reservation_id=t.reservation_id WHERE t.reservation_id=r.id AND t.attempt_id=a.attempt_id AND t.state='committed' AND t.generation=a.generation AND c.id::text=a.publication_receipt->>'attachmentId')
 OR (SELECT count(*) FROM tw_identity.storage_dispatch_v2 d WHERE d.attempt_id=a.attempt_id)<>(CASE WHEN a.transfer_kind='single' THEN 1 ELSE a.part_count+2 END)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2 d WHERE d.attempt_id=a.attempt_id AND (d.state<>'acknowledged' OR d.result_digest IS NULL))
 THEN RAISE EXCEPTION 'Removal target not confirmed' USING errcode='40001';END IF;
 RETURN a;
END $function$
;
-- Preserve the existing signature and admin-only EXECUTE ACL. Positive
-- evidence and release are now one transaction, not separately committed
-- transitions. The caller must be a trusted operator who has received the
-- adapter's exact acknowledgment and verified scoped absence under the
-- established exclusive writer policy. No externally callable transport.
CREATE OR REPLACE FUNCTION tw_identity.record_committed_draft_removal_v3(p_job uuid,p_dispatch uuid,p_digest text,p_observed boolean)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $finish$
DECLARE j tw_identity.storage_removal_jobs_v3%rowtype;a tw_identity.storage_attempts_v2%rowtype;r tw_identity.attachment_reservations%rowtype;stamp timestamptz;expected text;
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' OR p_job IS NULL OR p_dispatch IS NULL OR p_observed IS NULL
 OR (p_observed AND (p_digest IS NULL OR p_digest!~'^[a-f0-9]{64}$')) OR (NOT p_observed AND p_digest IS NOT NULL)
 THEN RAISE EXCEPTION 'Invalid administrative observation' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=p_job;
 IF j.dispatch_id IS DISTINCT FROM p_dispatch THEN RAISE EXCEPTION 'Removal dispatch mismatch' USING errcode='42501';END IF;
 -- An acknowledged retry only returns the already committed result; it
 -- cannot issue another provider request or release the charge twice.
 IF j.state='observed' AND p_observed AND j.observation_digest=p_digest THEN
  IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.attachment_reservations r ON r.id=a.applicant_reservation_id
    WHERE a.attempt_id=j.attempt_id AND r.id=j.reservation_id AND a.cleaned_at=j.observed_at AND r.released_at=j.observed_at AND r.release_reason='verified_absent' AND r.cleanup_key=j.job_id) THEN RETURN;END IF;
  RAISE EXCEPTION 'Removal receipt inconsistent' USING errcode='40001';
 END IF;
 IF j.state='unknown' AND NOT p_observed THEN RETURN;END IF;
 IF j.state<>'spent' THEN RAISE EXCEPTION 'Removal observation unavailable' USING errcode='40001';END IF;
 IF NOT p_observed THEN
  UPDATE tw_identity.storage_removal_jobs_v3 SET state='unknown' WHERE job_id=p_job AND dispatch_id=p_dispatch AND state='spent';
  IF NOT FOUND THEN RAISE EXCEPTION 'Removal observation conflict' USING errcode='40001';END IF;
  RETURN;
 END IF;
 a:=tw_identity.removal_target_v3(j.reservation_id,true);
 SELECT * INTO STRICT j FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=p_job FOR UPDATE;
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=j.reservation_id FOR UPDATE;
 expected:=tw_identity.removal_observation_digest_v3(j.job_id,j.dispatch_id,a.attempt_id,a.destination_id,a.fingerprint,a.object_id,a.generation,a.expected_bytes);
 IF j.state<>'spent' OR j.dispatch_id IS DISTINCT FROM p_dispatch OR a.attempt_id<>j.attempt_id OR r.org_id<>j.org_id OR r.cleanup_key IS DISTINCT FROM j.job_id OR p_digest IS DISTINCT FROM expected
 THEN RAISE EXCEPTION 'Removal evidence mismatch' USING errcode='40001';END IF;
 stamp:=clock_timestamp();
 UPDATE tw_identity.storage_removal_jobs_v3 SET state='observed',observation_digest=p_digest,observed_at=stamp WHERE job_id=p_job AND state='spent';
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal observation conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.storage_attempts_v2 SET recovery_frozen_at=stamp,cleaned_at=stamp WHERE attempt_id=a.attempt_id AND cleaned_at IS NULL AND recovery_frozen_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal attempt conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.attachment_reservations SET released_at=stamp,release_reason='verified_absent' WHERE id=r.id AND released_at IS NULL AND cleanup_key=j.job_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal reservation conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.data_submissions SET revision=revision+1,updated_at=stamp WHERE id=r.submission_id AND status='draft';
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal draft conflict' USING errcode='40001';END IF;
 INSERT INTO tw_identity.audit(actor_id,org_id,event,target_id) VALUES(j.requester_id,j.org_id,'attachment_cleanup_completed',r.submission_id);
END $finish$;
REVOKE ALL ON FUNCTION tw_identity.record_committed_draft_removal_v3(uuid,uuid,text,boolean),tw_identity.storage_guard_attempt_v2(),tw_identity.storage_retain_attempt_charge_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
