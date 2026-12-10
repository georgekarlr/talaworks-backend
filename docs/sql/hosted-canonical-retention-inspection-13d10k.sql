-- 13D10K: inactive retained-capacity policy and inspection-only boundary.
-- No changes to existing availability guards or feature flags in this step.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate,tw_identity.attachment_reservations,tw_identity.approval_output_reservations,tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2,tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2 IN ACCESS EXCLUSIVE MODE;
 IF NOT ((SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid JOIN pg_roles m ON m.oid=a.member JOIN pg_roles gr ON gr.oid=a.grantor WHERE r.rolname IN ('tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner') AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid WHERE r.rolname IN ('tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner'))=2) OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',r.oid,'MEMBER'))
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.attachment_reservations) OR EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations)
 OR to_regclass('tw_identity.storage_retained_capacity_v2') IS NOT NULL OR to_regclass('tw_identity.storage_recovery_jobs_v2') IS NOT NULL
 OR EXISTS(SELECT 1 FROM (VALUES ('tw_attachment_http_private.inspection_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean)'),('tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb)'),('tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text)'),('public.tw_attachment_http_v2_recovery_open(uuid,uuid,uuid,uuid,jsonb)'),('public.tw_attachment_http_v2_recovery_observe(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text)')) v(s) WHERE to_regprocedure(v.s) IS NOT NULL)
 THEN RAISE EXCEPTION 'Requires inactive empty storage foundation';END IF;
END $preflight$;
CREATE TABLE tw_identity.storage_retained_capacity_v2(
 singleton boolean PRIMARY KEY CHECK(singleton),
 enabled boolean NOT NULL DEFAULT false,
 policy_version text NOT NULL CHECK(policy_version='retained-capacity-v1'),
 acknowledged_at timestamptz NOT NULL
);
ALTER TABLE tw_identity.storage_retained_capacity_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_identity.storage_retained_capacity_v2 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_api_login,tw_attachment_cleanup_login,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
-- Unseeded mode; no caller can turn it on. This predicate is not yet
-- connected to existing lifecycle/destination availability guards.
CREATE FUNCTION tw_identity.storage_retained_capacity_ready_v2(p_destination uuid)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $ready$
 SELECT EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2 WHERE singleton AND enabled AND policy_version='retained-capacity-v1')
 AND EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2 WHERE singleton)
 AND EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND NOT attachment_cleanup_enabled AND NOT managed_cleanup_worker_enabled AND NOT byos_cleanup_worker_enabled AND NOT staff_output_cleanup_worker_enabled AND NOT multipart_cleanup_enabled AND NOT multipart_committed_cleanup_enabled)
 AND EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2 b JOIN tw_identity.attachment_destinations d ON d.id=b.destination_id WHERE d.enabled AND d.verified_at IS NOT NULL AND (p_destination IS NULL OR d.id=p_destination))
$ready$;
REVOKE ALL ON FUNCTION tw_identity.storage_retained_capacity_ready_v2(uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_api_login,tw_attachment_cleanup_login,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;

-- Never release a reservation with a v2 attempt, even after publication.
-- Never-claimed cancellation remains subject to existing domain gates.
CREATE FUNCTION tw_identity.storage_retain_attempt_charge_v2() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $retain$
BEGIN
 IF tg_op='UPDATE' THEN
  IF new.released_at IS NOT DISTINCT FROM old.released_at THEN RETURN new;END IF;
 END IF;
 IF tg_table_schema<>'tw_identity' OR tg_table_name NOT IN ('attachment_reservations','approval_output_reservations') THEN RAISE EXCEPTION 'Unexpected retention trigger';END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a WHERE (tg_table_name='attachment_reservations' AND a.applicant_reservation_id=old.id) OR (tg_table_name='approval_output_reservations' AND a.output_reservation_id=old.id))
 THEN RAISE EXCEPTION 'Attempted reservation capacity retained' USING errcode='40001';END IF;
 IF tg_op='DELETE' THEN RETURN old;END IF;RETURN new;
END $retain$;
REVOKE ALL ON FUNCTION tw_identity.storage_retain_attempt_charge_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_api_login,tw_attachment_cleanup_login,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER storage_retain_applicant_charge_v2 BEFORE UPDATE OF released_at OR DELETE ON tw_identity.attachment_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_retain_attempt_charge_v2();
CREATE TRIGGER storage_retain_output_charge_v2 BEFORE UPDATE OF released_at OR DELETE ON tw_identity.approval_output_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_retain_attempt_charge_v2();

CREATE TABLE tw_identity.storage_recovery_jobs_v2(
 job_id uuid PRIMARY KEY,
 attempt_id uuid NOT NULL UNIQUE REFERENCES tw_identity.storage_attempts_v2(attempt_id),
 operation_id uuid NOT NULL REFERENCES tw_identity.storage_dispatch_v2(operation_id),
 operator_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 operator_session uuid NOT NULL,
 approved_by uuid NOT NULL REFERENCES tw_identity.principals(id),
 destination_id uuid NOT NULL REFERENCES tw_identity.attachment_destinations(id),
 fingerprint text NOT NULL CHECK(fingerprint ~ '^[0-9a-f]{64}$'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL,
 assertion_id uuid UNIQUE,
 opened_at timestamptz,
 evidence jsonb,
 completed_at timestamptz,
 CHECK(approved_by<>operator_id),
 CHECK(expires_at>created_at AND expires_at<=created_at+interval '5 minutes'),
 CHECK((assertion_id IS NULL)=(opened_at IS NULL)),
 CHECK(opened_at IS NULL OR (opened_at>=created_at AND opened_at<expires_at)),
 CHECK((evidence IS NULL)=(completed_at IS NULL)),
 CHECK(completed_at IS NULL OR (opened_at IS NOT NULL AND completed_at>=opened_at AND completed_at<expires_at AND jsonb_typeof(evidence)='object'))
);
ALTER TABLE tw_identity.storage_recovery_jobs_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_identity.storage_recovery_jobs_v2 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_api_login,tw_attachment_cleanup_login,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE FUNCTION tw_identity.storage_inspection_immutable_v2() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $job$
BEGIN
 IF (new.job_id,new.attempt_id,new.operation_id,new.operator_id,new.operator_session,new.approved_by,new.destination_id,new.fingerprint,new.created_at,new.expires_at)
 IS DISTINCT FROM (old.job_id,old.attempt_id,old.operation_id,old.operator_id,old.operator_session,old.approved_by,old.destination_id,old.fingerprint,old.created_at,old.expires_at)
 OR old.completed_at IS NOT NULL
 OR (old.opened_at IS NOT NULL AND (new.opened_at,new.assertion_id) IS DISTINCT FROM (old.opened_at,old.assertion_id))
 OR (old.opened_at IS NULL AND new.completed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'Inspection history immutable' USING errcode='40001';END IF;
 RETURN new;
END $job$;
REVOKE ALL ON FUNCTION tw_identity.storage_inspection_immutable_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_api_login,tw_attachment_cleanup_login,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER storage_inspection_immutable_v2 BEFORE UPDATE ON tw_identity.storage_recovery_jobs_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_inspection_immutable_v2();
CREATE TRIGGER storage_inspection_no_delete_v2 BEFORE DELETE ON tw_identity.storage_recovery_jobs_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER storage_inspection_no_truncate_v2 BEFORE TRUNCATE ON tw_identity.storage_recovery_jobs_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();

GRANT USAGE ON SCHEMA tw_identity,tw_attachment_http_private TO tw_attachment_http_cleanup_owner;
GRANT SELECT ON tw_identity.storage_recovery_jobs_v2,tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,tw_identity.storage_attempt_budget_v2 TO tw_attachment_http_cleanup_owner;
GRANT SELECT(id,state) ON tw_identity.principals TO tw_attachment_http_cleanup_owner;
GRANT SELECT(subject) ON tw_attachment_http_private.registry TO tw_attachment_http_cleanup_owner;
GRANT UPDATE(assertion_id,opened_at,evidence,completed_at) ON tw_identity.storage_recovery_jobs_v2 TO tw_attachment_http_cleanup_owner;
GRANT UPDATE(recovery_frozen_at) ON tw_identity.storage_attempts_v2 TO tw_attachment_http_cleanup_owner;
GRANT UPDATE(singleton) ON tw_identity.storage_attempt_budget_v2 TO tw_attachment_http_cleanup_owner;
CREATE POLICY storage_inspection_job_read_v2 ON tw_identity.storage_recovery_jobs_v2 FOR SELECT TO tw_attachment_http_cleanup_owner USING(true);
CREATE POLICY storage_inspection_job_update_v2 ON tw_identity.storage_recovery_jobs_v2 FOR UPDATE TO tw_attachment_http_cleanup_owner USING(completed_at IS NULL) WITH CHECK(true);
CREATE POLICY storage_inspection_attempt_read_v2 ON tw_identity.storage_attempts_v2 FOR SELECT TO tw_attachment_http_cleanup_owner USING(published_at IS NULL AND cleaned_at IS NULL AND phase IN ('executing','uncertain'));
CREATE POLICY storage_inspection_attempt_freeze_v2 ON tw_identity.storage_attempts_v2 FOR UPDATE TO tw_attachment_http_cleanup_owner USING(published_at IS NULL AND cleaned_at IS NULL AND phase IN ('executing','uncertain') AND recovery_frozen_at IS NULL) WITH CHECK(published_at IS NULL AND cleaned_at IS NULL AND phase IN ('executing','uncertain') AND recovery_frozen_at IS NOT NULL);
CREATE POLICY storage_inspection_dispatch_read_v2 ON tw_identity.storage_dispatch_v2 FOR SELECT TO tw_attachment_http_cleanup_owner USING(state IN ('spent','unknown'));
CREATE POLICY storage_inspection_budget_read_v2 ON tw_identity.storage_attempt_budget_v2 FOR SELECT TO tw_attachment_http_cleanup_owner USING(true);
CREATE POLICY storage_inspection_budget_lock_v2 ON tw_identity.storage_attempt_budget_v2 FOR UPDATE TO tw_attachment_http_cleanup_owner USING(true) WITH CHECK(false);
CREATE POLICY storage_inspection_principal_read_v2 ON tw_identity.principals FOR SELECT TO tw_attachment_http_cleanup_owner USING(EXISTS(SELECT 1 FROM tw_identity.storage_recovery_jobs_v2 j WHERE j.operator_id=principals.id OR j.approved_by=principals.id));
CREATE POLICY storage_inspection_registry_read_v2 ON tw_attachment_http_private.registry FOR SELECT TO tw_attachment_http_cleanup_owner USING(true);
GRANT EXECUTE ON FUNCTION tw_identity.actor(),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.storage_lock_budget_v2() TO tw_attachment_http_cleanup_owner;

CREATE FUNCTION tw_attachment_http_private.inspection_job_v2(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,p_open boolean)
 RETURNS tw_identity.storage_recovery_jobs_v2 LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $inspect$
DECLARE j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype;
 c jsonb; old_singular text:=current_setting('request.jwt.claim',true);
 old_plural text:=current_setting('request.jwt.claims',true); old_sub text:=current_setting('request.jwt.claim.sub',true);
BEGIN
 IF current_user<>'tw_attachment_http_cleanup_owner' OR p_open IS NULL OR tw_attachment_http_private.machine_ok('cleanup') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Inspection denied' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.storage_recovery_jobs_v2 WHERE job_id=p_job FOR UPDATE;
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id;
 IF p_operator IS DISTINCT FROM j.operator_id OR p_session IS DISTINCT FROM j.operator_session OR p_assertion IS NULL
 OR j.completed_at IS NOT NULL OR j.expires_at<=clock_timestamp()
 OR (j.destination_id,j.fingerprint) IS DISTINCT FROM (a.destination_id,a.fingerprint)
 OR p_manifest IS DISTINCT FROM jsonb_build_array(jsonb_build_object('destinationId',a.destination_id,'mode',a.mode,'fingerprint',a.fingerprint))
 OR tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM tw_identity.principals WHERE id=j.operator_id AND state='active')
 OR NOT EXISTS(SELECT 1 FROM tw_identity.principals WHERE id=j.approved_by AND state='active')
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE subject=j.operator_id OR subject=j.approved_by)
 OR (p_open AND (j.opened_at IS NOT NULL OR a.recovery_frozen_at IS NOT NULL))
 OR (NOT p_open AND (j.opened_at IS NULL OR j.assertion_id IS DISTINCT FROM p_assertion OR a.recovery_frozen_at IS NULL))
 THEN RAISE EXCEPTION 'Inspection scope denied' USING errcode='42501';END IF;
 c:=jsonb_build_object('sub',p_operator,'session_id',p_session,'is_anonymous',false);
 PERFORM set_config('request.jwt.claim',c::text,true);
 PERFORM set_config('request.jwt.claims',c::text,true);
 PERFORM set_config('request.jwt.claim.sub',p_operator::text,true);
 IF tw_identity.actor() IS DISTINCT FROM p_operator THEN RAISE EXCEPTION 'Inspection actor denied' USING errcode='42501';END IF;
 PERFORM set_config('request.jwt.claim',coalesce(old_singular,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_plural,''),true);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 RETURN j;
END $inspect$;
CREATE FUNCTION tw_attachment_http_private.recovery_open_v2(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb)
 RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $open$
DECLARE j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype; d tw_identity.storage_dispatch_v2%rowtype;
BEGIN
 j:=tw_attachment_http_private.inspection_job_v2(p_job,p_operator,p_session,p_assertion,p_manifest,true);
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id;
 SELECT * INTO STRICT d FROM tw_identity.storage_dispatch_v2 WHERE operation_id=j.operation_id AND attempt_id=a.attempt_id AND state IN ('spent','unknown');
 UPDATE tw_identity.storage_attempts_v2 SET recovery_frozen_at=clock_timestamp() WHERE attempt_id=a.attempt_id AND recovery_frozen_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Inspection freeze denied';END IF;
 UPDATE tw_identity.storage_recovery_jobs_v2 SET assertion_id=p_assertion,opened_at=clock_timestamp() WHERE job_id=p_job AND opened_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Inspection open denied';END IF;
 RETURN jsonb_build_object('jobId',j.job_id,'attemptId',a.attempt_id,'action','inspect','reservationId',coalesce(a.applicant_reservation_id,a.output_reservation_id),'objectId',a.object_id,
 'destinationId',a.destination_id,'fingerprint',a.fingerprint,'mode',a.mode,'kind',a.transfer_kind,'bytes',a.expected_bytes,'sha256',a.expected_sha256,
 'expiresAt',floor(extract(epoch from a.expires_at)*1000)::bigint,'jobExpiresAt',floor(extract(epoch from j.expires_at)*1000)::bigint,
 'partBytes',a.part_bytes,'partCount',a.part_count,'providerId',a.provider_session,'generation',a.generation,'cleanupKey',NULL,
 'operation',jsonb_build_object('operationId',d.operation_id,'intentDigest',d.intent_digest,'action',d.action,'partNumber',d.part_number,'partLength',d.part_length,'partSha1',d.part_sha1,'partSha256',d.part_sha256));
END $open$;
CREATE FUNCTION tw_attachment_http_private.recovery_observe_v2(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,p_operation uuid,p_intent text,p_provider text,p_digest text)
 RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $observe$
DECLARE j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype; d tw_identity.storage_dispatch_v2%rowtype;
BEGIN
 j:=tw_attachment_http_private.inspection_job_v2(p_job,p_operator,p_session,p_assertion,p_manifest,false);
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id;
 SELECT * INTO STRICT d FROM tw_identity.storage_dispatch_v2 WHERE operation_id=j.operation_id AND attempt_id=a.attempt_id AND state IN ('spent','unknown');
 IF p_operation IS DISTINCT FROM d.operation_id OR p_intent IS DISTINCT FROM d.intent_digest
 OR p_provider IS NULL OR p_provider !~ '^[A-Za-z0-9._-]{1,512}$' OR p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$'
 OR (d.action IN ('part','finish') AND p_provider IS DISTINCT FROM a.provider_session)
 THEN RAISE EXCEPTION 'Inspection evidence conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.storage_recovery_jobs_v2 SET evidence=jsonb_build_object('kind','positive-observation','providerId',p_provider,'operationId',p_operation,'intentDigest',p_intent,'evidenceDigest',p_digest),completed_at=clock_timestamp() WHERE job_id=p_job AND completed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Inspection completion denied';END IF;RETURN true;
END $observe$;
CREATE FUNCTION public.tw_attachment_http_v2_recovery_open(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb)
 RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$ SELECT tw_attachment_http_private.recovery_open_v2(p_job,p_operator,p_session,p_assertion,p_manifest) $f$;
CREATE FUNCTION public.tw_attachment_http_v2_recovery_observe(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,p_operation uuid,p_intent text,p_provider text,p_digest text)
 RETURNS boolean LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$ SELECT tw_attachment_http_private.recovery_observe_v2(p_job,p_operator,p_session,p_assertion,p_manifest,p_operation,p_intent,p_provider,p_digest) $f$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.inspection_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean),
 tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb),
 tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text),
 public.tw_attachment_http_v2_recovery_open(uuid,uuid,uuid,uuid,jsonb),
 public.tw_attachment_http_v2_recovery_observe(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_api_login,tw_attachment_cleanup_login,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
GRANT tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.inspection_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text) OWNER TO tw_attachment_http_cleanup_owner;
SET LOCAL ROLE tw_attachment_http_guard_owner;
GRANT EXECUTE ON FUNCTION tw_attachment_http_private.machine_ok(text) TO tw_attachment_http_cleanup_owner;
RESET ROLE;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_cleanup_owner;
REVOKE tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner FROM postgres GRANTED BY postgres RESTRICT;
DO $invariants$
BEGIN
 IF NOT ((SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid JOIN pg_roles m ON m.oid=a.member JOIN pg_roles gr ON gr.oid=a.grantor WHERE r.rolname IN ('tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner') AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid WHERE r.rolname IN ('tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner'))=2) OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_recovery_jobs_v2)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR has_schema_privilege('tw_attachment_http_cleanup_owner','tw_attachment_http_private','CREATE')
 OR EXISTS(SELECT 1 FROM (VALUES ('tw_attachment_http_private.inspection_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean)'),('tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb)'),('tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text)'),('public.tw_attachment_http_v2_recovery_open(uuid,uuid,uuid,uuid,jsonb)'),('public.tw_attachment_http_v2_recovery_observe(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text)')) v(sig) JOIN pg_proc p ON p.oid=to_regprocedure(v.sig) CROSS JOIN pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','authenticator','tw_attachment_http_transfer','tw_attachment_http_cleanup','supabase_auth_admin') AND has_function_privilege(r.oid,p.oid,'EXECUTE'))
 OR EXISTS(SELECT 1 FROM (VALUES ('tw_identity.storage_retained_capacity_v2'),('tw_identity.storage_recovery_jobs_v2')) v(rel) JOIN pg_class c ON c.oid=to_regclass(v.rel) CROSS JOIN pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','authenticator','tw_attachment_http_transfer','tw_attachment_http_cleanup') AND (has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE') OR has_any_column_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE')))
 THEN RAISE EXCEPTION 'Inspection boundary must remain disabled';END IF;
END $invariants$;
