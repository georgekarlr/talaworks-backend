-- Inactive D3 positive-only recovery inspection. No removal, resumption,
-- publication, capacity release, provider mutation or external grant.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_attachment_attempts_v1,
 tw_identity.workflow_attachment_reservations,tw_identity.workflow_attachment_publications_v1,
 tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p'))<>69
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_multipart_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1)
 THEN RAISE EXCEPTION 'Inactive D3 recovery prerequisites required';END IF;
END $preflight$;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN workflow_attachment_recovery_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_attachment_recovery_review_only_v1 CHECK(NOT workflow_attachment_recovery_enabled);
-- Immutable approval is also the permanent freeze marker. The original
-- attempt remains held. No approval replacement, implicit unfreeze or expiry release.
CREATE TABLE tw_identity.workflow_recovery_jobs_v1(
 job_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),attempt_id uuid NOT NULL UNIQUE,org_id uuid NOT NULL,
 destination_id uuid NOT NULL,operation_id uuid NOT NULL,intent_digest text NOT NULL CHECK(intent_digest~'^[a-f0-9]{64}$'),
 approved_by uuid NOT NULL REFERENCES tw_identity.principals(id),operator_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),expires_at timestamptz NOT NULL,
 CHECK(approved_by<>operator_id AND expires_at>approved_at AND expires_at<=approved_at+interval '10 minutes'),
 UNIQUE(job_id,org_id,operator_id),UNIQUE(job_id,org_id,operation_id,intent_digest),
 FOREIGN KEY(attempt_id,org_id,destination_id) REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id,destination_id)
);
CREATE TABLE tw_identity.workflow_recovery_opens_v1(
 job_id uuid PRIMARY KEY,org_id uuid NOT NULL,operator_id uuid NOT NULL,operator_session uuid NOT NULL,
 assertion_id uuid NOT NULL UNIQUE,opened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(job_id,org_id,operator_id,operator_session,assertion_id),
 FOREIGN KEY(job_id,org_id,operator_id) REFERENCES tw_identity.workflow_recovery_jobs_v1(job_id,org_id,operator_id)
);
CREATE TABLE tw_identity.workflow_recovery_evidence_v1(
 job_id uuid PRIMARY KEY,org_id uuid NOT NULL,operator_id uuid NOT NULL,operator_session uuid NOT NULL,assertion_id uuid NOT NULL,
 operation_id uuid NOT NULL,intent_digest text NOT NULL,provider_id text NOT NULL CHECK(provider_id~'^[A-Za-z0-9._-]{1,512}$'),
 evidence_digest text NOT NULL CHECK(evidence_digest~'^[a-f0-9]{64}$'),observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(job_id,org_id,operator_id,operator_session,assertion_id) REFERENCES tw_identity.workflow_recovery_opens_v1(job_id,org_id,operator_id,operator_session,assertion_id),
 FOREIGN KEY(job_id,org_id,operation_id,intent_digest) REFERENCES tw_identity.workflow_recovery_jobs_v1(job_id,org_id,operation_id,intent_digest)
);
ALTER TABLE tw_identity.workflow_recovery_jobs_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_recovery_jobs_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER recovery_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_recovery_jobs_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER recovery_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_recovery_jobs_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER recovery_review_only_v1 BEFORE INSERT ON tw_identity.workflow_recovery_jobs_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_identity.workflow_recovery_opens_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_recovery_opens_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER recovery_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_recovery_opens_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER recovery_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_recovery_opens_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER recovery_review_only_v1 BEFORE INSERT ON tw_identity.workflow_recovery_opens_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_identity.workflow_recovery_evidence_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_recovery_evidence_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER recovery_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_recovery_evidence_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER recovery_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_recovery_evidence_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER recovery_review_only_v1 BEFORE INSERT ON tw_identity.workflow_recovery_evidence_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
CREATE OR REPLACE FUNCTION tw_identity.workflow_private_attempt_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid)
RETURNS tw_identity.workflow_attachment_reservations LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $attempt$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;
BEGIN
 r:=tw_identity.workflow_private_request_v1(p_request,p_destination,p_mode,p_fingerprint);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1 a WHERE a.attempt_id=p_attempt AND a.reservation_id=r.id AND a.org_id=r.org_id AND a.actor_id=auth.uid() AND a.session_id::text=auth.jwt()->>'session_id' AND a.destination_id=r.destination_id AND a.object_id=r.object_id AND a.transfer_kind='single' AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_jobs_v1 j WHERE j.attempt_id=a.attempt_id))
 THEN RAISE EXCEPTION 'Workflow attempt denied' USING errcode='42501';END IF;
 RETURN r;
END $attempt$;

CREATE OR REPLACE FUNCTION tw_identity.workflow_multipart_attempt_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid)
RETURNS tw_identity.workflow_attachment_attempts_v1 LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $attempt$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_attachment_attempts_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_multipart_request_v1(p_request,p_destination,p_mode,p_fingerprint);
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=p_attempt AND reservation_id=r.id AND org_id=r.org_id AND actor_id=auth.uid() AND session_id::text=auth.jwt()->>'session_id' AND transfer_kind='multipart' AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_jobs_v1 j WHERE j.attempt_id=p_attempt) FOR UPDATE;
 RETURN a;
END $attempt$;

-- Freeze the ordinary ledgers independently of the helper call path.
CREATE FUNCTION tw_identity.workflow_recovery_freeze_guard_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $guard$
BEGIN
 PERFORM tw_identity.storage_lock_budget_v2();
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_jobs_v1 WHERE attempt_id=NEW.attempt_id)
 THEN RAISE EXCEPTION 'Workflow attempt frozen for recovery' USING errcode='40001';END IF;
 RETURN NEW;
END $guard$;
CREATE TRIGGER workflow_recovery_freeze_v1 BEFORE INSERT ON tw_identity.workflow_attachment_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_recovery_freeze_guard_v1();
CREATE TRIGGER workflow_recovery_freeze_v1 BEFORE INSERT ON tw_identity.workflow_attachment_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_recovery_freeze_guard_v1();
CREATE TRIGGER workflow_recovery_freeze_v1 BEFORE INSERT ON tw_identity.workflow_multipart_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_recovery_freeze_guard_v1();
CREATE TRIGGER workflow_recovery_freeze_v1 BEFORE INSERT ON tw_identity.workflow_multipart_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_recovery_freeze_guard_v1();
CREATE TRIGGER workflow_recovery_freeze_v1 BEFORE INSERT ON tw_identity.workflow_attachment_publications_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_recovery_freeze_guard_v1();
-- Private exact unresolved operation projection. Only positive observations
-- remove ordinary pending work; missing rows do not establish provider absence.
CREATE FUNCTION tw_identity.workflow_recovery_pending_v1(p_attempt uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $pending$
DECLARE a tw_identity.workflow_attachment_attempts_v1%rowtype;result jsonb;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=p_attempt FOR UPDATE;
 IF a.transfer_kind='single' THEN
  SELECT jsonb_build_object('operationId',d.operation_id,'intentDigest',d.intent_digest,'action','put','sequence',1,
   'partNumber',NULL,'partLength',NULL,'partSha1',NULL,'partSha256',NULL,'providerId',NULL) INTO STRICT result
  FROM tw_identity.workflow_attachment_dispatch_v1 d WHERE d.attempt_id=a.attempt_id AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_observations_v1 o WHERE o.operation_id=d.operation_id);
 ELSE
  SELECT jsonb_build_object('operationId',d.operation_id,'intentDigest',d.intent_digest,'action',d.action,'sequence',d.sequence,
   'partNumber',d.part_number,'partLength',d.part_length,'partSha1',d.part_sha1,'partSha256',d.part_sha256,'providerId',d.provider_id) INTO STRICT result
  FROM tw_identity.workflow_multipart_dispatch_v1 d WHERE d.attempt_id=a.attempt_id AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_observations_v1 o WHERE o.operation_id=d.operation_id);
 END IF;
 RETURN result;
END $pending$;
-- Recheck owner membership and current manager/owner group+step access.
-- Do not use active applicant visit context; expired/terminal visits are
-- precisely the case that ordinary transfer commands cannot resolve.
CREATE FUNCTION tw_identity.workflow_recovery_scope_v1(p_attempt uuid,p_owner uuid,p_operator uuid)
RETURNS tw_identity.workflow_attachment_reservations LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $scope$
DECLARE a tw_identity.workflow_attachment_attempts_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR p_owner IS NULL OR p_operator IS NULL OR p_owner=p_operator
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_recovery_enabled)
 THEN RAISE EXCEPTION 'Recovery unavailable' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=p_attempt FOR UPDATE;
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=a.reservation_id AND org_id=a.org_id FOR UPDATE;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id JOIN tw_identity.principals p ON p.id=o.owner_id
 WHERE o.id=r.org_id AND o.status='active' AND o.owner_id=p_owner AND m.status='active' AND p.state='active' FOR SHARE OF o,m,p;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recovery approver unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.groups WHERE id=r.group_id AND org_id=r.org_id AND status<>'archived' FOR SHARE;
 IF NOT FOUND OR coalesce(tw_identity.data_staff_role(r.org_id,r.group_id,p_operator) IN ('Owner','Manager'),false) IS NOT TRUE
 OR tw_identity.workflow_staff_step_allowed(r.org_id,r.group_id,r.version,r.step_id,p_operator) IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM tw_identity.memberships m JOIN tw_identity.principals p ON p.id=m.principal_id WHERE m.org_id=r.org_id AND m.principal_id=p_operator AND m.status='active' AND p.state='active')
 OR r.expires_at+interval '120 seconds'>clock_timestamp()
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 WHERE attempt_id=a.attempt_id)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 WHERE reservation_id=r.id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(r.object_id,'workflow',r.id,r.destination_id,r.field_id))
 OR NOT EXISTS(SELECT 1 FROM tw_identity.database_workflow_transfer_completion_v1 h WHERE h.attempt_id=a.attempt_id AND h.org_id=a.org_id)
 OR NOT coalesce(tw_identity.runtime_destination_registered(r.destination_id),false)
 OR NOT coalesce(tw_identity.physical_binding_matches(r.destination_id,r.binding_mode,r.binding_fingerprint),false)
 THEN RAISE EXCEPTION 'Recovery scope denied' USING errcode='42501';END IF;
 RETURN r;
END $scope$;
CREATE FUNCTION tw_identity.workflow_recovery_approve_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $approve$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;op jsonb;j tw_identity.workflow_recovery_jobs_v1%rowtype;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['attemptId','operationId','operatorId','confirm']),false) OR q->'confirm' IS DISTINCT FROM 'true'::jsonb
 THEN RAISE EXCEPTION 'Recovery confirmation required';END IF;
 r:=tw_identity.workflow_recovery_scope_v1((q->>'attemptId')::uuid,tw_identity.actor(),(q->>'operatorId')::uuid);
 op:=tw_identity.workflow_recovery_pending_v1((q->>'attemptId')::uuid);
 IF op->>'operationId' IS DISTINCT FROM q->>'operationId' THEN RAISE EXCEPTION 'Recovery operation changed';END IF;
 INSERT INTO tw_identity.workflow_recovery_jobs_v1(attempt_id,org_id,destination_id,operation_id,intent_digest,approved_by,operator_id,expires_at)
 VALUES((q->>'attemptId')::uuid,r.org_id,r.destination_id,(op->>'operationId')::uuid,op->>'intentDigest',tw_identity.actor(),(q->>'operatorId')::uuid,clock_timestamp()+interval '9 minutes') RETURNING * INTO j;
 RETURN jsonb_build_object('jobId',j.job_id,'status','approved-held');
END $approve$;
CREATE FUNCTION tw_identity.workflow_recovery_open_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $open$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_attachment_attempts_v1%rowtype;op jsonb;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['jobId','assertionId']),false) THEN RAISE EXCEPTION 'Invalid recovery scope';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=(q->>'jobId')::uuid FOR UPDATE;
 IF j.operator_id IS DISTINCT FROM tw_identity.actor() OR j.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'Recovery operator denied';END IF;
 r:=tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=j.attempt_id;
 op:=tw_identity.workflow_recovery_pending_v1(a.attempt_id);
 IF (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest) THEN RAISE EXCEPTION 'Recovery operation changed';END IF;
 INSERT INTO tw_identity.workflow_recovery_opens_v1(job_id,org_id,operator_id,operator_session,assertion_id)
 VALUES(j.job_id,j.org_id,j.operator_id,(auth.jwt()->>'session_id')::uuid,(q->>'assertionId')::uuid);
 RETURN jsonb_build_object('jobId',j.job_id,'attemptId',a.attempt_id,'reservationId',r.id,'objectId',r.object_id,
 'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,'kind',a.transfer_kind,
 'bytes',r.expected_bytes,'sha256',r.expected_sha256,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,
 'jobExpiresAt',floor(extract(epoch from j.expires_at)*1000)::bigint,'partBytes',a.part_bytes,'partCount',a.part_count,'operation',op);
END $open$;
CREATE FUNCTION tw_identity.workflow_recovery_observe_v1(q jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $observe$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;o tw_identity.workflow_recovery_opens_v1%rowtype;
 r tw_identity.workflow_attachment_reservations%rowtype;op jsonb;provider text;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['jobId','assertionId','operationId','intentDigest','providerId','evidenceDigest']),false)
 THEN RAISE EXCEPTION 'Invalid recovery evidence';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=(q->>'jobId')::uuid FOR UPDATE;
 SELECT * INTO STRICT o FROM tw_identity.workflow_recovery_opens_v1 WHERE job_id=j.job_id;
 IF j.operator_id IS DISTINCT FROM tw_identity.actor() OR o.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id'
 OR o.assertion_id::text IS DISTINCT FROM q->>'assertionId' OR j.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'Recovery assertion denied';END IF;
 r:=tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 op:=tw_identity.workflow_recovery_pending_v1(j.attempt_id);provider:=q->>'providerId';
 IF (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR (q->>'operationId',q->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR provider IS NULL OR provider!~'^[A-Za-z0-9._-]{1,512}$' OR q->>'evidenceDigest' IS NULL OR q->>'evidenceDigest'!~'^[a-f0-9]{64}$'
 OR (op->>'action' IN ('part','finish') AND provider IS DISTINCT FROM op->>'providerId')
 THEN RAISE EXCEPTION 'Recovery evidence conflict';END IF;
 INSERT INTO tw_identity.storage_generation_identity_v1(destination_id,provider_identifier,d2_attempt_id,workflow_attempt_id)
 VALUES(j.destination_id,provider,NULL,j.attempt_id) ON CONFLICT(destination_id,provider_identifier) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 WHERE destination_id=j.destination_id AND provider_identifier=provider AND workflow_attempt_id=j.attempt_id AND d2_attempt_id IS NULL)
 THEN RAISE EXCEPTION 'Recovery provider identity collision';END IF;
 INSERT INTO tw_identity.workflow_recovery_evidence_v1(job_id,org_id,operator_id,operator_session,assertion_id,operation_id,intent_digest,provider_id,evidence_digest)
 VALUES(j.job_id,j.org_id,o.operator_id,o.operator_session,o.assertion_id,j.operation_id,j.intent_digest,provider,q->>'evidenceDigest');
 RETURN true;
END $observe$;
CREATE OR REPLACE FUNCTION tw_identity.database_quota_scope_v1(p_table text,p_row jsonb)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $scope$
DECLARE o uuid;
BEGIN
 IF p_row IS NULL OR jsonb_typeof(p_row)<>'object' THEN RAISE EXCEPTION 'Invalid quota row' USING errcode='23514';END IF;
 CASE
 WHEN p_table='organizations' THEN o:=(p_row->>'id')::uuid;
 WHEN p_table IN ('approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','audit','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','memberships') THEN o:=(p_row->>'org_id')::uuid;
 WHEN p_table IN ('approval_output_drafts','approval_output_releases','data_case_events','data_case_workflow','multipart_upload_sessions','storage_attempts_v2') THEN
  SELECT s.org_id INTO o FROM tw_identity.data_submissions s WHERE s.id=(p_row->>'submission_id')::uuid;
 WHEN p_table IN ('byos_destination_bindings','managed_destination_bindings','storage_destination_budget_v2','storage_generation_identity_v1','storage_object_identity_v2') THEN
  SELECT d.org_id INTO o FROM tw_identity.attachment_destinations d WHERE d.id=(p_row->>'destination_id')::uuid;
 WHEN p_table IN ('attachment_transfer_attempts','committed_attachments') THEN
  SELECT r.org_id INTO o FROM tw_identity.attachment_reservations r WHERE r.id=(p_row->>'reservation_id')::uuid;
 WHEN p_table IN ('storage_dispatch_v2','storage_recovery_jobs_v2') THEN
  SELECT s.org_id INTO o FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id WHERE a.attempt_id=(p_row->>'attempt_id')::uuid;
 WHEN p_table='approval_output_reservations' THEN
  SELECT s.org_id INTO o FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE d.id=(p_row->>'draft_id')::uuid;
 WHEN p_table='multipart_upload_parts' THEN
  SELECT s.org_id INTO o FROM tw_identity.multipart_upload_sessions m JOIN tw_identity.data_submissions s ON s.id=m.submission_id WHERE m.id=(p_row->>'session_id')::uuid;
 WHEN p_table IN ('workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') THEN o:=(p_row->>'org_id')::uuid;
 WHEN p_table='workflow_optional_closures' THEN
  SELECT u.org_id INTO o FROM tw_identity.workflow_submission_units u
   WHERE u.visit_id=(p_row->>'visit_id')::uuid AND u.id=(p_row->>'submission_id')::uuid;
 WHEN p_table='workflow_attachment_reservation_receipts' THEN
  SELECT r.org_id INTO o FROM tw_identity.workflow_attachment_reservations r WHERE r.id=(p_row->>'reservation_id')::uuid;
 ELSE RAISE EXCEPTION 'Unmapped quota relation' USING errcode='23514';
 END CASE;
 IF o IS NULL AND NOT (p_table='audit' AND p_row ? 'org_id' AND p_row->'org_id'='null'::jsonb) THEN RAISE EXCEPTION 'Missing quota organization' USING errcode='23514';END IF;
 RETURN o;
END $scope$;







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
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_generation_identity_v1','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_optional_closures','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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








CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_recovery_jobs_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_recovery_jobs_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_recovery_opens_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_recovery_opens_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_recovery_evidence_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_recovery_evidence_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
REVOKE ALL ON FUNCTION tw_identity.workflow_recovery_freeze_guard_v1(),tw_identity.workflow_recovery_pending_v1(uuid),tw_identity.workflow_recovery_scope_v1(uuid,uuid,uuid),
 tw_identity.workflow_recovery_approve_v1(jsonb),tw_identity.workflow_recovery_open_v1(jsonb),tw_identity.workflow_recovery_observe_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE OR REPLACE FUNCTION tw_attachment_http_private.authorize_workflow_storage_call_v1(p_expected_operation text, p_envelope text, p_signature text)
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
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['workflow.claim','workflow.spend','workflow.observe','workflow.storedTarget','workflow.publish','workflow.receipt','workflow.resolveDestination','workflow.reserve','workflow.page','workflow.downloadTarget','workflow.receiptLookup','workflow.cancel','workflow.reservationPage','workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish','workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve'])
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
 expected_mac:=extensions.hmac(convert_to('talaworks-workflow-storage-proof-v1'||chr(10)||p_envelope,'UTF8'),key_bytes,'sha256');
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






CREATE OR REPLACE FUNCTION tw_attachment_http_private.dispatch_workflow_storage_v1(p_operation text,p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $dispatch$
DECLARE e jsonb;v jsonb;expected text;prior_context text;result jsonb;
BEGIN
 -- Even valid proof is not permission to activate this candidate.
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND CASE WHEN p_operation IN ('workflow.page','workflow.downloadTarget') THEN workflow_attachment_reads_enabled WHEN p_operation IN ('workflow.cancel','workflow.reservationPage') THEN workflow_attachment_cancellation_enabled WHEN p_operation IN ('workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve') THEN workflow_attachment_recovery_enabled WHEN p_operation IN ('workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish') THEN workflow_attachment_multipart_enabled AND workflow_attachment_transfers_enabled WHEN p_operation='workflow.reserve' THEN workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled AND workflow_attachment_transfers_enabled ELSE workflow_attachment_transfers_enabled END)
 THEN RAISE EXCEPTION 'Workflow storage unavailable' USING errcode='42501';END IF;
 prior_context:=current_setting('tw.user_storage_context',true);
 e:=tw_attachment_http_private.begin_workflow_storage_call_v1(p_operation,p_envelope,p_signature);
 v:=e->'payload';
 expected:=CASE p_operation
  WHEN 'workflow.recoveryApprove' THEN 'p_request'
  WHEN 'workflow.recoveryOpen' THEN 'p_request'
  WHEN 'workflow.recoveryObserve' THEN 'p_request'
  WHEN 'workflow.multipartDiscover' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartClaim' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartWork' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartSpend' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_part_sha1,p_part_sha256,p_request,p_sequence'
  WHEN 'workflow.multipartObserve' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_provider,p_request,p_result'
  WHEN 'workflow.multipartStoredTarget' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartPublish' THEN 'p_attempt,p_bytes,p_destination,p_fingerprint,p_generation,p_mime,p_mode,p_request,p_sha256'
  WHEN 'workflow.cancel' THEN 'p_request'
  WHEN 'workflow.reservationPage' THEN 'p_after,p_limit,p_request'
  WHEN 'workflow.reserve' THEN 'p_request'
  WHEN 'workflow.page' THEN 'p_after,p_limit,p_request'
  WHEN 'workflow.downloadTarget' THEN 'p_attachment,p_request'
  WHEN 'workflow.receiptLookup' THEN 'p_request'
  WHEN 'workflow.resolveDestination' THEN 'p_request'
  WHEN 'workflow.claim' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.spend' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_request'
  WHEN 'workflow.observe' THEN 'p_attempt,p_destination,p_fingerprint,p_generation,p_intent,p_mode,p_operation,p_request,p_result'
  WHEN 'workflow.storedTarget' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.publish' THEN 'p_attempt,p_bytes,p_destination,p_fingerprint,p_generation,p_mime,p_mode,p_request,p_sha256'
  WHEN 'workflow.receipt' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  ELSE NULL END;
 IF expected IS NULL OR (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(v) k) IS DISTINCT FROM expected
 OR EXISTS(SELECT 1 FROM jsonb_each(v) j WHERE CASE WHEN j.key='p_request' THEN jsonb_typeof(j.value)<>'object' WHEN j.key IN ('p_bytes','p_limit','p_sequence') THEN jsonb_typeof(j.value)<>'number' WHEN j.key IN ('p_after','p_part_sha1','p_part_sha256') THEN jsonb_typeof(j.value) NOT IN ('string','null') ELSE jsonb_typeof(j.value)<>'string' END)
 THEN RAISE EXCEPTION 'Invalid workflow proof payload' USING errcode='42501';END IF;
 CASE p_operation
  WHEN 'workflow.recoveryApprove' THEN result:=tw_identity.workflow_recovery_approve_v1(v->'p_request');
  WHEN 'workflow.recoveryOpen' THEN result:=tw_identity.workflow_recovery_open_v1(v->'p_request');
  WHEN 'workflow.recoveryObserve' THEN result:=to_jsonb(tw_identity.workflow_recovery_observe_v1(v->'p_request'));
  WHEN 'workflow.multipartDiscover' THEN result:=tw_identity.workflow_multipart_discover_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.multipartClaim' THEN result:=tw_identity.workflow_multipart_claim_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.multipartWork' THEN result:=tw_identity.workflow_multipart_work_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.multipartSpend' THEN result:=to_jsonb(tw_identity.workflow_multipart_spend_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,(v->>'p_sequence')::integer,v->>'p_intent',v->>'p_part_sha1',v->>'p_part_sha256'));
  WHEN 'workflow.multipartObserve' THEN result:=to_jsonb(tw_identity.workflow_multipart_observe_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent',v->>'p_provider',v->>'p_result'));
  WHEN 'workflow.multipartStoredTarget' THEN result:=tw_identity.workflow_multipart_stored_target_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.multipartPublish' THEN result:=tw_identity.workflow_multipart_publish_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,v->>'p_generation',(v->>'p_bytes')::bigint,v->>'p_sha256',v->>'p_mime');
  WHEN 'workflow.cancel' THEN result:=tw_identity.workflow_cancel_unclaimed_v1(v->'p_request');
  WHEN 'workflow.reservationPage' THEN result:=tw_identity.workflow_reservation_page_v1(v->'p_request',(v->>'p_after')::uuid,(v->>'p_limit')::integer);
  WHEN 'workflow.reserve' THEN result:=tw_identity.workflow_signed_reserve_v1(v->'p_request');
  WHEN 'workflow.page' THEN result:=tw_identity.workflow_signed_read_v1(v->'p_request',(v->>'p_after')::uuid,(v->>'p_limit')::integer,NULL::uuid);
  WHEN 'workflow.downloadTarget' THEN result:=tw_identity.workflow_signed_read_v1(v->'p_request',NULL::uuid,NULL::integer,(v->>'p_attachment')::uuid);
  WHEN 'workflow.receiptLookup' THEN result:=tw_identity.workflow_signed_receipt_lookup_v1(v->'p_request');
  WHEN 'workflow.resolveDestination' THEN result:=tw_identity.workflow_private_resolve_destination_v1(v->'p_request');
  WHEN 'workflow.claim' THEN result:=tw_identity.workflow_private_claim_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.spend' THEN result:=to_jsonb(tw_identity.workflow_private_spend_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent'));
  WHEN 'workflow.observe' THEN result:=to_jsonb(tw_identity.workflow_private_observe_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent',v->>'p_generation',v->>'p_result'));
  WHEN 'workflow.storedTarget' THEN result:=tw_identity.workflow_private_stored_target_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.publish' THEN result:=tw_identity.workflow_private_publish_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,v->>'p_generation',(v->>'p_bytes')::bigint,v->>'p_sha256',v->>'p_mime');
  WHEN 'workflow.receipt' THEN result:=tw_identity.workflow_private_publication_receipt_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  ELSE RAISE EXCEPTION 'Workflow operation denied' USING errcode='42501';
 END CASE;
 PERFORM set_config('tw.user_storage_context',coalesce(prior_context,''),true);
 RETURN result;
END $dispatch$;





COMMIT;
