-- Inactive multipart ledger foundation. No signed routes, provider requests,
-- credentials, activation, publication bridge or recovery mutation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO, YMD';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_attachment_attempts_v1,
 tw_identity.workflow_attachment_reservations,tw_identity.database_workflow_transfer_completion_v1,
 tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT array_agg(c.relname::text ORDER BY c.relname COLLATE "C") FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p')) IS DISTINCT FROM ARRAY['approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','challenge_config','challenges','committed_attachments','data_case_events','data_case_workflow','data_intake_gate','data_submissions','database_attempt_completion_v1','database_case_completion_v1','database_workflow_transfer_completion_v1','database_workflow_unit_completion_v1','database_workflow_visit_completion_v1','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','identities','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organization_database_quota_v1','organizations','principals','storage_attempt_budget_v2','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_generation_identity_v1','storage_object_identity_v2','storage_recovery_jobs_v2','storage_retained_capacity_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits']
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_transfer_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.database_workflow_transfer_completion_v1)
 THEN RAISE EXCEPTION 'Inactive multipart prerequisite required';END IF;
END $preflight$;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN workflow_attachment_multipart_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_attachment_multipart_review_only_v1 CHECK(NOT workflow_attachment_multipart_enabled);
-- Attempt ID is the multipart application session identity. No synthetic
-- D2 session, no second reservation, no duplicate physical charge.
ALTER TABLE tw_identity.workflow_attachment_attempts_v1
 ADD COLUMN transfer_kind text NOT NULL DEFAULT 'single',
 ADD COLUMN part_bytes integer,
 ADD COLUMN part_count integer,
 ADD CONSTRAINT workflow_transfer_geometry_v1 CHECK((transfer_kind='single' AND part_bytes IS NULL AND part_count IS NULL)
 OR (transfer_kind='multipart' AND part_bytes IS NOT NULL AND part_count=2 AND part_bytes BETWEEN 5000000 AND 8388608)),
 ADD CONSTRAINT workflow_multipart_attempt_kind_v1 UNIQUE(attempt_id,org_id,destination_id,transfer_kind);
-- Immutable, one operation per sequence. Current bounded geometry has
-- exactly two parts; start=1, part=2/3, finish=4.
CREATE TABLE tw_identity.workflow_multipart_dispatch_v1(
 operation_id uuid PRIMARY KEY,attempt_id uuid NOT NULL,org_id uuid NOT NULL,destination_id uuid NOT NULL,
 transfer_kind text GENERATED ALWAYS AS ('multipart'::text) STORED,
 sequence integer NOT NULL CHECK(sequence BETWEEN 1 AND 4),
 action text NOT NULL CHECK(action IN ('start','part','finish')),
 intent_digest text NOT NULL CHECK(intent_digest~'^[a-f0-9]{64}$'),
 provider_id text CHECK(provider_id~'^[A-Za-z0-9._-]{1,512}$'),
 part_number integer,part_length integer,part_sha1 text,part_sha256 text,
 spent_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(attempt_id,sequence),
 UNIQUE(operation_id,attempt_id,org_id,destination_id,sequence,intent_digest),
 FOREIGN KEY(attempt_id,org_id,destination_id,transfer_kind) REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id,destination_id,transfer_kind),
 CHECK((action='start' AND sequence=1 AND provider_id IS NULL AND part_number IS NULL AND part_length IS NULL AND part_sha1 IS NULL AND part_sha256 IS NULL)
 OR (action='part' AND sequence IN (2,3) AND provider_id IS NOT NULL AND part_number IS NOT NULL AND part_number=sequence-1 AND part_length IS NOT NULL AND part_length BETWEEN 1 AND 8388608 AND part_sha1 IS NOT NULL AND part_sha1~'^[a-f0-9]{40}$' AND part_sha256 IS NOT NULL AND part_sha256~'^[a-f0-9]{64}$')
 OR (action='finish' AND sequence=4 AND provider_id IS NOT NULL AND part_number IS NULL AND part_length IS NULL AND part_sha1 IS NULL AND part_sha256 IS NULL))
);
CREATE TABLE tw_identity.workflow_multipart_observations_v1(
 operation_id uuid PRIMARY KEY,attempt_id uuid NOT NULL,org_id uuid NOT NULL,destination_id uuid NOT NULL,
 sequence integer NOT NULL CHECK(sequence BETWEEN 1 AND 4),intent_digest text NOT NULL,
 provider_id text NOT NULL CHECK(provider_id~'^[A-Za-z0-9._-]{1,512}$'),
 result_digest text NOT NULL CHECK(result_digest~'^[a-f0-9]{64}$'),
 observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(attempt_id,sequence),
 FOREIGN KEY(operation_id,attempt_id,org_id,destination_id,sequence,intent_digest)
 REFERENCES tw_identity.workflow_multipart_dispatch_v1(operation_id,attempt_id,org_id,destination_id,sequence,intent_digest)
);
ALTER TABLE tw_identity.workflow_multipart_dispatch_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_multipart_dispatch_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER multipart_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_multipart_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER multipart_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_multipart_dispatch_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER multipart_review_only_v1 BEFORE INSERT ON tw_identity.workflow_multipart_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_identity.workflow_multipart_observations_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_multipart_observations_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER multipart_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_multipart_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER multipart_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_multipart_observations_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER multipart_review_only_v1 BEFORE INSERT ON tw_identity.workflow_multipart_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
CREATE OR REPLACE FUNCTION tw_identity.guard_workflow_attempt_admission_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $claim$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;
BEGIN
 IF TG_RELID<>'tw_identity.workflow_attachment_attempts_v1'::regclass OR TG_OP<>'INSERT' OR TG_LEVEL<>'ROW' OR TG_WHEN<>'BEFORE' THEN
  RAISE EXCEPTION 'Workflow attempt context denied' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_transfers_enabled AND workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled)
 THEN RAISE EXCEPTION 'Workflow transfer inactive' USING errcode='42501';END IF;
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=NEW.reservation_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 c WHERE c.reservation_id=r.id) OR r.expires_at<=clock_timestamp() OR (NEW.transfer_kind='single' AND r.expected_bytes>5000000) OR (NEW.transfer_kind='multipart' AND (r.expected_bytes NOT BETWEEN 5000001 AND 10485760 OR NEW.part_bytes<>least(r.expected_bytes-1,8388608) OR NEW.part_count<>2 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_multipart_enabled))) OR r.org_id<>NEW.org_id OR r.applicant_id<>NEW.actor_id
 OR r.object_id<>NEW.object_id OR r.destination_id<>NEW.destination_id OR r.field_id<>NEW.field_id
 THEN RAISE EXCEPTION 'Workflow attempt scope unavailable' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_check_budget_v2(r.destination_id,r.expected_bytes,1);
 RETURN NEW;
END $claim$;


-- Existing single request helper remains unchanged and denies >5 MB.
CREATE FUNCTION tw_identity.workflow_multipart_transaction_scope_v1(
 p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step_instance uuid,p_unit uuid,p_field uuid,
 p_visit_revision integer,p_step_revision integer,p_unit_revision integer,
 p_reservation uuid,p_actor uuid,p_session uuid,p_destination uuid,p_mode text,p_fingerprint text
) RETURNS tw_identity.workflow_attachment_reservations
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $scope$
DECLARE v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;
 u tw_identity.workflow_submission_units%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;
 d tw_identity.attachment_destinations%rowtype;w tw_identity.workflow_versions%rowtype;
 f jsonb;c jsonb;visibility jsonb;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true
 OR p_actor IS NULL OR p_session IS NULL OR auth.uid() IS DISTINCT FROM p_actor
 OR auth.jwt()->>'session_id' IS DISTINCT FROM p_session::text
 OR tw_identity.actor() IS DISTINCT FROM p_actor
 OR p_visit_revision IS NULL OR p_visit_revision NOT BETWEEN 1 AND 2147483646
 OR p_step_revision IS NULL OR p_step_revision NOT BETWEEN 1 AND 2147483646
 OR p_unit_revision IS NULL OR p_unit_revision NOT BETWEEN 1 AND 2147483646
 THEN RAISE EXCEPTION 'Workflow transaction identity denied' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 PERFORM 1 FROM tw_identity.data_intake_gate WHERE singleton
 AND workflow_attachment_transfers_enabled AND workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow transfer unavailable' USING errcode='42501';END IF;
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'applicant');
 SELECT * INTO STRICT s FROM tw_identity.workflow_step_instances WHERE visit_id=v.id AND id=p_step_instance FOR UPDATE;
 SELECT * INTO STRICT u FROM tw_identity.workflow_submission_units WHERE visit_id=v.id AND step_instance_id=s.id AND id=p_unit FOR UPDATE;
 IF (v.revision,s.revision,u.revision) IS DISTINCT FROM (p_visit_revision,p_step_revision,p_unit_revision)
 OR u.state NOT IN ('awaiting_submission','draft')
 OR (u.kind='primary' AND s.state<>'awaiting_submission') OR (u.kind='additional' AND s.state<>'in_review')
 THEN RAISE EXCEPTION 'Workflow transaction revision or state denied' USING errcode='40001';END IF;
 SELECT * INTO STRICT w FROM tw_identity.workflow_versions WHERE (org_id,group_id,version)=(v.org_id,v.group_id,v.version) AND sealed_at IS NOT NULL;
 IF w.attachment_destination_id IS DISTINCT FROM p_destination THEN RAISE EXCEPTION 'Workflow binding denied' USING errcode='42501';END IF;
 SELECT * INTO STRICT d FROM tw_identity.attachment_destinations WHERE (org_id,group_id,id)=(v.org_id,v.group_id,p_destination) FOR UPDATE;
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=p_reservation FOR UPDATE;
 IF (r.org_id,r.group_id,r.version,r.application_id,r.applicant_id,r.visit_id,r.step_id,r.step_instance_id,r.form_id,r.submission_id,r.field_id,r.destination_id,r.binding_mode,r.binding_fingerprint)
 IS DISTINCT FROM (v.org_id,v.group_id,v.version,v.application_id,p_actor,v.id,s.step_id,s.id,u.form_id,u.id,p_field,p_destination,p_mode,p_fingerprint)
 OR (r.visit_revision::bigint+1,r.step_revision,r.submission_revision::bigint+1) IS DISTINCT FROM (v.revision::bigint,s.revision,u.revision::bigint)
 OR r.expires_at<=clock_timestamp() OR r.expected_bytes NOT BETWEEN 5000001 AND 10485760
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 c WHERE c.reservation_id=r.id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_multipart_enabled)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_reservation_receipts WHERE reservation_id=r.id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(r.object_id,'workflow',r.id,r.destination_id,r.field_id))
 OR NOT coalesce(tw_identity.runtime_destination_registered(d.id),false)
 OR NOT coalesce(tw_identity.physical_binding_matches(d.id,r.binding_mode,r.binding_fingerprint),false)
 THEN RAISE EXCEPTION 'Workflow transaction scope denied' USING errcode='42501';END IF;
 SELECT e.value INTO STRICT f FROM tw_identity.workflow_forms t CROSS JOIN LATERAL jsonb_array_elements(t.definition->'fields') e
 WHERE (t.org_id,t.group_id,t.version,t.step_id,t.id,t.purpose)=(u.org_id,u.group_id,u.version,u.step_id,u.form_id,u.kind) AND e.value->>'id'=r.field_id::text;
 IF f->>'type' IS DISTINCT FROM 'attachment' OR NOT coalesce(f->'allowedMimeTypes' ? r.expected_mime,false)
 OR (f->>'maxBytes' IS NOT NULL AND r.expected_bytes>(f->>'maxBytes')::bigint)
 THEN RAISE EXCEPTION 'Workflow field policy denied' USING errcode='42501';END IF;
 c:=tw_identity.workflow_unit_condition_context(u);
 IF c IS NOT NULL THEN
  visibility:=tw_identity.workflow_unit_visibility(u,u.answers,false);
  IF NOT coalesce((visibility->'visibleFieldIds') ? r.field_id::text,false) THEN RAISE EXCEPTION 'Workflow field hidden' USING errcode='42501';END IF;
 END IF;
 RETURN r;
END $scope$;

CREATE FUNCTION tw_identity.workflow_multipart_request_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text)
RETURNS tw_identity.workflow_attachment_reservations LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $ctx$
DECLARE s jsonb;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(p_request,ARRAY['reservationId','scope']),false)
 OR NOT coalesce(tw_identity.workflow_exact_keys(p_request->'scope',ARRAY['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','fieldId','visitRevision','stepRevision','submissionRevision']),false)
 THEN RAISE EXCEPTION 'Invalid multipart scope';END IF;
 s:=p_request->'scope';
 RETURN tw_identity.workflow_multipart_transaction_scope_v1((s->>'organizationId')::uuid,(s->>'groupId')::uuid,(s->>'applicationId')::uuid,
 (s->>'visitId')::uuid,(s->>'stepInstanceId')::uuid,(s->>'submissionId')::uuid,(s->>'fieldId')::uuid,
 (s->>'visitRevision')::integer,(s->>'stepRevision')::integer,(s->>'submissionRevision')::integer,
 (p_request->>'reservationId')::uuid,auth.uid(),(auth.jwt()->>'session_id')::uuid,p_destination,p_mode,p_fingerprint);
END $ctx$;
CREATE FUNCTION tw_identity.workflow_multipart_claim_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $claim$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_attachment_attempts_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_multipart_request_v1(p_request,p_destination,p_mode,p_fingerprint);
 INSERT INTO tw_identity.workflow_attachment_attempts_v1(attempt_id,reservation_id,org_id,actor_id,session_id,object_id,destination_id,field_id,transfer_kind,part_bytes,part_count)
 VALUES(gen_random_uuid(),r.id,r.org_id,auth.uid(),(auth.jwt()->>'session_id')::uuid,r.object_id,r.destination_id,r.field_id,'multipart',least(r.expected_bytes-1,8388608)::integer,2) RETURNING * INTO a;
 RETURN jsonb_build_object('sessionId',a.attempt_id,'bytes',r.expected_bytes,'partBytes',a.part_bytes,'partCount',a.part_count,'state','start_pending','confirmedParts',0,'confirmedBytes',0,'pendingPart',NULL);
END $claim$;
CREATE FUNCTION tw_identity.workflow_multipart_attempt_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid)
RETURNS tw_identity.workflow_attachment_attempts_v1 LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $attempt$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_attachment_attempts_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_multipart_request_v1(p_request,p_destination,p_mode,p_fingerprint);
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=p_attempt AND reservation_id=r.id AND org_id=r.org_id AND actor_id=auth.uid() AND session_id::text=auth.jwt()->>'session_id' AND transfer_kind='multipart' FOR UPDATE;
 RETURN a;
END $attempt$;
CREATE FUNCTION tw_identity.workflow_multipart_spend_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid,p_operation uuid,p_sequence integer,p_intent text,p_part_sha1 text,p_part_sha256 text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $spend$
DECLARE a tw_identity.workflow_attachment_attempts_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;
 n integer;provider text;part integer;len integer;action_name text;
BEGIN
 a:=tw_identity.workflow_multipart_attempt_v1(p_request,p_destination,p_mode,p_fingerprint,p_attempt);
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=a.reservation_id;
 SELECT count(*)::integer INTO n FROM tw_identity.workflow_multipart_observations_v1 WHERE attempt_id=a.attempt_id;
 IF p_sequence IS NULL OR p_sequence<>n+1 OR p_sequence NOT BETWEEN 1 AND 4
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_dispatch_v1 d WHERE d.attempt_id=a.attempt_id AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_observations_v1 o WHERE o.operation_id=d.operation_id))
 THEN RAISE EXCEPTION 'Multipart dispatch unresolved' USING errcode='40001';END IF;
 IF p_sequence>1 THEN SELECT provider_id INTO STRICT provider FROM tw_identity.workflow_multipart_observations_v1 WHERE attempt_id=a.attempt_id AND sequence=1;END IF;
 action_name:=CASE WHEN p_sequence=1 THEN 'start' WHEN p_sequence=4 THEN 'finish' ELSE 'part' END;
 IF action_name='part' THEN part:=p_sequence-1;len:=least(a.part_bytes,r.expected_bytes-(part-1)::bigint*a.part_bytes)::integer;END IF;
 PERFORM tw_identity.storage_check_budget_v2(a.destination_id,0,0);
 INSERT INTO tw_identity.workflow_multipart_dispatch_v1(operation_id,attempt_id,org_id,destination_id,sequence,action,intent_digest,provider_id,part_number,part_length,part_sha1,part_sha256)
 VALUES(p_operation,a.attempt_id,a.org_id,a.destination_id,p_sequence,action_name,p_intent,provider,part,len,p_part_sha1,p_part_sha256);
 RETURN true;
END $spend$;
CREATE FUNCTION tw_identity.workflow_multipart_observe_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid,p_operation uuid,p_intent text,p_provider text,p_result text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $observe$
DECLARE a tw_identity.workflow_attachment_attempts_v1%rowtype;d tw_identity.workflow_multipart_dispatch_v1%rowtype;
BEGIN
 a:=tw_identity.workflow_multipart_attempt_v1(p_request,p_destination,p_mode,p_fingerprint,p_attempt);
 SELECT * INTO STRICT d FROM tw_identity.workflow_multipart_dispatch_v1 WHERE operation_id=p_operation AND attempt_id=a.attempt_id AND intent_digest=p_intent;
 IF d.sequence>1 AND d.provider_id IS DISTINCT FROM p_provider THEN RAISE EXCEPTION 'Multipart provider mismatch';END IF;
 -- Future trusted adapter must verify actual positive provider evidence.
 INSERT INTO tw_identity.workflow_multipart_observations_v1(operation_id,attempt_id,org_id,destination_id,sequence,intent_digest,provider_id,result_digest)
 VALUES(d.operation_id,a.attempt_id,a.org_id,a.destination_id,d.sequence,d.intent_digest,p_provider,p_result);
 RETURN true;
END $observe$;
CREATE FUNCTION tw_identity.workflow_multipart_status_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $status$
DECLARE a tw_identity.workflow_attachment_attempts_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;
 n integer;pending integer;start_ok boolean;finish_spent boolean;
BEGIN
 a:=tw_identity.workflow_multipart_attempt_v1(p_request,p_destination,p_mode,p_fingerprint,p_attempt);
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=a.reservation_id;
 SELECT count(*)::integer INTO n FROM tw_identity.workflow_multipart_observations_v1 WHERE attempt_id=a.attempt_id AND sequence IN (2,3);
 SELECT part_number INTO pending FROM tw_identity.workflow_multipart_dispatch_v1 d WHERE d.attempt_id=a.attempt_id AND d.action='part' AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_observations_v1 o WHERE o.operation_id=d.operation_id);
 start_ok:=EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_observations_v1 WHERE attempt_id=a.attempt_id AND sequence=1);
 finish_spent:=EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_dispatch_v1 WHERE attempt_id=a.attempt_id AND sequence=4);
 RETURN jsonb_build_object('sessionId',a.attempt_id,'bytes',r.expected_bytes,'partBytes',a.part_bytes,'partCount',a.part_count,
 'state',CASE WHEN NOT start_ok THEN 'start_pending' WHEN finish_spent THEN 'finalize_pending' ELSE 'uploading' END,
 'confirmedParts',n,'confirmedBytes',least(r.expected_bytes,n::bigint*a.part_bytes),'pendingPart',pending);
END $status$;
-- Same destination/provider identity for every multipart acknowledgment;
-- shared immutable registry accepts only the same attempt's reuse.
CREATE OR REPLACE FUNCTION tw_identity.register_storage_generation_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $register$
DECLARE identifiers text[];identifier text;dest uuid;d2 uuid;wf uuid;
BEGIN
 IF TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Generation context denied';END IF;
 IF TG_RELID='tw_identity.storage_attempts_v2'::regclass AND TG_OP='UPDATE' THEN
  identifiers:=ARRAY[CASE WHEN NEW.generation IS DISTINCT FROM OLD.generation THEN NEW.generation END,
   CASE WHEN NEW.provider_session IS DISTINCT FROM OLD.provider_session THEN NEW.provider_session END];
  dest:=NEW.destination_id;d2:=NEW.attempt_id;
 ELSIF TG_RELID='tw_identity.workflow_attachment_observations_v1'::regclass AND TG_OP='INSERT' THEN
  identifiers:=ARRAY[NEW.generation];dest:=NEW.destination_id;wf:=NEW.attempt_id;
 ELSIF TG_RELID='tw_identity.workflow_multipart_observations_v1'::regclass AND TG_OP='INSERT' THEN
  identifiers:=ARRAY[NEW.provider_id];dest:=NEW.destination_id;wf:=NEW.attempt_id;
 ELSE RAISE EXCEPTION 'Generation context denied';END IF;
 FOREACH identifier IN ARRAY identifiers LOOP
  IF identifier IS NULL THEN CONTINUE;END IF;
  INSERT INTO tw_identity.storage_generation_identity_v1(destination_id,provider_identifier,d2_attempt_id,workflow_attempt_id)
   VALUES(dest,identifier,d2,wf) ON CONFLICT(destination_id,provider_identifier) DO NOTHING;
  IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 i
   WHERE i.destination_id=dest AND i.provider_identifier=identifier
   AND (i.d2_attempt_id,i.workflow_attempt_id) IS NOT DISTINCT FROM (d2,wf))
  THEN RAISE EXCEPTION 'Provider identity collision' USING errcode='40001';END IF;
 END LOOP;
 RETURN NULL;
END $register$;

CREATE TRIGGER workflow_multipart_generation_v1 AFTER INSERT ON tw_identity.workflow_multipart_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.register_storage_generation_v1();
ALTER TABLE tw_identity.database_workflow_transfer_completion_v1
 DROP CONSTRAINT database_workflow_transfer_completion_v1_initial_bytes_check,
 ADD CONSTRAINT workflow_transfer_initial_geometry_v1 CHECK(initial_bytes IN (69632,98304));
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
 WHEN p_table IN ('workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') THEN o:=(p_row->>'org_id')::uuid;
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
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_generation_identity_v1','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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







CREATE OR REPLACE FUNCTION tw_identity.account_workflow_transfer_completion_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC' SET datestyle='ISO, YMD' AS $hold$
DECLARE held bigint;allocated bigint:=0;consumed bigint:=0;released bigint:=0;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' OR TG_OP<>'INSERT'
 OR TG_TABLE_NAME NOT IN ('workflow_attachment_attempts_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1')
 THEN RAISE EXCEPTION 'Invalid workflow transfer accounting context';END IF;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=NEW.org_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow quota unavailable';END IF;
 IF TG_TABLE_NAME='workflow_attachment_attempts_v1' THEN
  allocated:=CASE WHEN NEW.transfer_kind='multipart' THEN 65536+8192*(NEW.part_count+2) ELSE 69632 END;
  INSERT INTO tw_identity.database_workflow_transfer_completion_v1 VALUES(NEW.attempt_id,NEW.org_id,allocated,allocated);
 ELSE
  SELECT remaining_bytes INTO STRICT held FROM tw_identity.database_workflow_transfer_completion_v1 WHERE attempt_id=NEW.attempt_id AND org_id=NEW.org_id FOR UPDATE;
  consumed:=least(held,tw_identity.database_quota_row_bytes_v1(to_jsonb(NEW)));
  IF TG_TABLE_NAME='workflow_attachment_publications_v1' THEN released:=held-consumed;END IF;
  UPDATE tw_identity.database_workflow_transfer_completion_v1 SET remaining_bytes=held-consumed-released WHERE attempt_id=NEW.attempt_id AND org_id=NEW.org_id;
 END IF;
 UPDATE tw_identity.organization_database_quota_v1 SET reserved_bytes=reserved_bytes+allocated-consumed-released
 WHERE org_id=NEW.org_id AND reserved_bytes+allocated-consumed-released>=0 AND NOT enforcement_enabled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow transfer reserve unavailable';END IF;
 RETURN NULL;
END $hold$;

CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_multipart_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_multipart_dispatch_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_workflow_transfer_completion_v1 AFTER INSERT ON tw_identity.workflow_multipart_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_transfer_completion_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_multipart_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_multipart_observations_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_workflow_transfer_completion_v1 AFTER INSERT ON tw_identity.workflow_multipart_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_transfer_completion_v1();
REVOKE ALL ON FUNCTION tw_identity.workflow_multipart_transaction_scope_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,integer,uuid,uuid,uuid,uuid,text,text),
 tw_identity.workflow_multipart_request_v1(jsonb,uuid,text,text),
 tw_identity.workflow_multipart_claim_v1(jsonb,uuid,text,text),
 tw_identity.workflow_multipart_attempt_v1(jsonb,uuid,text,text,uuid),
 tw_identity.workflow_multipart_spend_v1(jsonb,uuid,text,text,uuid,uuid,integer,text,text,text),
 tw_identity.workflow_multipart_observe_v1(jsonb,uuid,text,text,uuid,uuid,text,text,text),
 tw_identity.workflow_multipart_status_v1(jsonb,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
COMMIT;
