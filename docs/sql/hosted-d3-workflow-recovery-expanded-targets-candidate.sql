-- Inactive D3 recovery expansion: acknowledged but unpublished and unfinished
-- sessions. Existing frozen approval/spend/evidence/terminal chain reused.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_attachment_attempts_v1,tw_identity.workflow_recovery_jobs_v1,tw_identity.workflow_removal_approvals_v1,tw_identity.workflow_removal_spends_v1,tw_identity.workflow_removal_terminals_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p'))<>79
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_removal_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_recovery_review_only_v1' AND convalidated)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_jobs_v1)
 THEN RAISE EXCEPTION 'Inactive expanded recovery prerequisites required';END IF;
END $guard$;
-- Select the exact last durable operation. An acknowledged operation is
-- still eligible for positive reinspection when unpublished. Never select
-- a preceding part/start when finish has been spent. Reject malformed
-- multiple outstanding operations rather than masking them.
CREATE VIEW tw_identity.workflow_recovery_operation_v1 WITH (security_invoker=true,security_barrier=true) AS
 SELECT d.attempt_id,d.operation_id,d.intent_digest,'put'::text AS action,1 AS sequence,
 NULL::integer AS part_number,NULL::integer AS part_length,NULL::text AS part_sha1,NULL::text AS part_sha256,NULL::text AS provider_id,o.generation AS acknowledged_provider
 FROM tw_identity.workflow_attachment_dispatch_v1 d
 JOIN tw_identity.workflow_attachment_attempts_v1 a ON a.attempt_id=d.attempt_id AND a.transfer_kind='single'
 LEFT JOIN tw_identity.workflow_attachment_observations_v1 o ON o.operation_id=d.operation_id AND o.attempt_id=d.attempt_id
 UNION ALL
 SELECT d.attempt_id,d.operation_id,d.intent_digest,d.action,d.sequence,d.part_number,d.part_length,d.part_sha1,d.part_sha256,d.provider_id,o.provider_id
 FROM tw_identity.workflow_multipart_dispatch_v1 d
 JOIN tw_identity.workflow_attachment_attempts_v1 a ON a.attempt_id=d.attempt_id AND a.transfer_kind='multipart'
 LEFT JOIN tw_identity.workflow_multipart_observations_v1 o ON o.operation_id=d.operation_id AND o.attempt_id=d.attempt_id
 WHERE NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_dispatch_v1 later WHERE later.attempt_id=d.attempt_id AND later.sequence>d.sequence)
 AND (SELECT count(*) FROM tw_identity.workflow_multipart_dispatch_v1 prior WHERE prior.attempt_id=d.attempt_id)=d.sequence
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_dispatch_v1 prior WHERE prior.attempt_id=d.attempt_id AND prior.sequence<d.sequence
   AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_observations_v1 ack WHERE ack.operation_id=prior.operation_id AND ack.attempt_id=prior.attempt_id));
REVOKE ALL ON tw_identity.workflow_recovery_operation_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_pending_v1(p_attempt uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE k record;
BEGIN
 PERFORM 1 FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=p_attempt FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recovery attempt unavailable';END IF;
 SELECT * INTO STRICT k FROM tw_identity.workflow_recovery_operation_v1 WHERE attempt_id=p_attempt;
 RETURN jsonb_build_object('operationId',k.operation_id,'intentDigest',k.intent_digest,'action',k.action,'sequence',k.sequence,
 'partNumber',k.part_number,'partLength',k.part_length,'partSha1',k.part_sha1,'partSha256',k.part_sha256,'providerId',k.provider_id);
END $f$;
CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_observe_v1(q jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $observe$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;o tw_identity.workflow_recovery_opens_v1%rowtype;
 r tw_identity.workflow_attachment_reservations%rowtype;op jsonb;provider text;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['assertionId','evidenceDigest','intentDigest','jobId','operationId','providerId']),false)
 THEN RAISE EXCEPTION 'Invalid recovery evidence';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=(q->>'jobId')::uuid FOR UPDATE;
 SELECT * INTO STRICT o FROM tw_identity.workflow_recovery_opens_v1 WHERE job_id=j.job_id;
 IF j.operator_id IS DISTINCT FROM tw_identity.actor() OR o.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id'
 OR o.assertion_id::text IS DISTINCT FROM q->>'assertionId' OR tw_identity.workflow_recovery_effective_expiry_v1(j.job_id,'inspection',j.expires_at)<=clock_timestamp() THEN RAISE EXCEPTION 'Recovery assertion denied';END IF;
 r:=tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 op:=tw_identity.workflow_recovery_pending_v1(j.attempt_id);provider:=q->>'providerId';
 IF (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR (q->>'operationId',q->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR provider IS NULL OR provider!~'^[A-Za-z0-9._-]{1,512}$' OR q->>'evidenceDigest' IS NULL OR q->>'evidenceDigest'!~'^[a-f0-9]{64}$'
 OR (op->>'action' IN ('part','finish') AND provider IS DISTINCT FROM op->>'providerId')
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_operation_v1 k WHERE k.attempt_id=j.attempt_id AND k.operation_id=j.operation_id AND k.acknowledged_provider IS NOT NULL AND k.acknowledged_provider IS DISTINCT FROM provider)
 THEN RAISE EXCEPTION 'Recovery evidence conflict';END IF;
 INSERT INTO tw_identity.storage_generation_identity_v1(destination_id,provider_identifier,d2_attempt_id,workflow_attempt_id)
 VALUES(j.destination_id,provider,NULL,j.attempt_id) ON CONFLICT(destination_id,provider_identifier) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 WHERE destination_id=j.destination_id AND provider_identifier=provider AND workflow_attempt_id=j.attempt_id AND d2_attempt_id IS NULL)
 THEN RAISE EXCEPTION 'Recovery provider identity collision';END IF;
 INSERT INTO tw_identity.workflow_recovery_evidence_v1(job_id,org_id,operator_id,operator_session,assertion_id,operation_id,intent_digest,provider_id,evidence_digest)
 VALUES(j.job_id,j.org_id,o.operator_id,o.operator_session,o.assertion_id,j.operation_id,j.intent_digest,provider,q->>'evidenceDigest');
 RETURN true;
END $observe$;


CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_recheck_observe_v1(q jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $observe$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;o tw_identity.workflow_recovery_opens_v1%rowtype;
 r tw_identity.workflow_attachment_reservations%rowtype;op jsonb;provider text;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['assertionId','evidenceDigest','intentDigest','jobId','operationId','providerId']),false)
 THEN RAISE EXCEPTION 'Invalid recovery evidence';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=(q->>'jobId')::uuid FOR UPDATE;
 SELECT * INTO STRICT o FROM tw_identity.workflow_recovery_opens_v1 WHERE job_id=j.job_id;
 PERFORM 1 FROM tw_identity.workflow_recovery_recheck_opens_v1 k JOIN tw_identity.workflow_recovery_rechecks_v1 c USING(job_id) WHERE k.job_id=j.job_id AND k.operator_session=o.operator_session AND k.assertion_id=o.assertion_id AND c.expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'Recheck unavailable';END IF;
 IF j.operator_id IS DISTINCT FROM tw_identity.actor() OR o.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id'
 OR o.assertion_id::text IS DISTINCT FROM q->>'assertionId' THEN RAISE EXCEPTION 'Recovery assertion denied';END IF;
 r:=tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 op:=tw_identity.workflow_recovery_pending_v1(j.attempt_id);provider:=q->>'providerId';
 IF (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR (q->>'operationId',q->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR provider IS NULL OR provider!~'^[A-Za-z0-9._-]{1,512}$' OR q->>'evidenceDigest' IS NULL OR q->>'evidenceDigest'!~'^[a-f0-9]{64}$'
 OR (op->>'action' IN ('part','finish') AND provider IS DISTINCT FROM op->>'providerId')
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_operation_v1 k WHERE k.attempt_id=j.attempt_id AND k.operation_id=j.operation_id AND k.acknowledged_provider IS NOT NULL AND k.acknowledged_provider IS DISTINCT FROM provider)
 THEN RAISE EXCEPTION 'Recovery evidence conflict';END IF;
 INSERT INTO tw_identity.storage_generation_identity_v1(destination_id,provider_identifier,d2_attempt_id,workflow_attempt_id)
 VALUES(j.destination_id,provider,NULL,j.attempt_id) ON CONFLICT(destination_id,provider_identifier) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 WHERE destination_id=j.destination_id AND provider_identifier=provider AND workflow_attempt_id=j.attempt_id AND d2_attempt_id IS NULL)
 THEN RAISE EXCEPTION 'Recovery provider identity collision';END IF;
 INSERT INTO tw_identity.workflow_recovery_evidence_v1(job_id,org_id,operator_id,operator_session,assertion_id,operation_id,intent_digest,provider_id,evidence_digest)
 VALUES(j.job_id,j.org_id,o.operator_id,o.operator_session,o.assertion_id,j.operation_id,j.intent_digest,provider,q->>'evidenceDigest');
 RETURN true;
END $observe$;



CREATE OR REPLACE FUNCTION tw_identity.workflow_removal_scope_v1(p_job uuid)
RETURNS tw_identity.workflow_attachment_reservations LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;e tw_identity.workflow_recovery_evidence_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;op jsonb;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_removal_enabled)
 THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=p_job FOR UPDATE;
 SELECT * INTO STRICT e FROM tw_identity.workflow_recovery_evidence_v1 WHERE job_id=j.job_id;
 r:=tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 op:=tw_identity.workflow_recovery_pending_v1(j.attempt_id);
 IF (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR op->>'action' NOT IN ('put','finish','start','part')
 OR (op->>'action' IN ('start','part') AND EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_dispatch_v1 WHERE attempt_id=j.attempt_id AND sequence=4))
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_operation_v1 k WHERE k.attempt_id=j.attempt_id AND k.acknowledged_provider IS NOT NULL AND k.acknowledged_provider IS DISTINCT FROM e.provider_id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 i WHERE i.destination_id=r.destination_id AND i.provider_identifier=e.provider_id AND i.workflow_attempt_id=j.attempt_id AND i.d2_attempt_id IS NULL)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t WHERE t.job_id=j.job_id)
 THEN RAISE EXCEPTION 'Removal requires exact recovered final object' USING errcode='42501';END IF;
 RETURN r;
END $f$;

CREATE OR REPLACE FUNCTION tw_identity.workflow_removal_target_v1(p_job uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_removal_approvals_v1%rowtype;k record;
BEGIN
 r:=tw_identity.workflow_removal_scope_v1(p_job);
 SELECT * INTO STRICT a FROM tw_identity.workflow_removal_approvals_v1 WHERE job_id=p_job FOR UPDATE;
 IF a.operator_id IS DISTINCT FROM tw_identity.actor() OR tw_identity.workflow_recovery_effective_expiry_v1(a.job_id,'removal',a.expires_at)<=clock_timestamp()
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_removal_spends_v1 WHERE job_id=p_job)
 THEN RAISE EXCEPTION 'Removal target unavailable';END IF;
 SELECT * INTO STRICT k FROM tw_identity.workflow_recovery_operation_v1 WHERE attempt_id=a.attempt_id;
 RETURN jsonb_build_object('kind',CASE WHEN k.action IN ('start','part') THEN 'unfinished' ELSE 'final' END,'sha256',r.expected_sha256,'jobId',a.job_id,'attemptId',a.attempt_id,'reservationId',r.id,'objectId',r.object_id,
 'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,'generation',a.provider_id,
 'expiresAt',floor(extract(epoch from tw_identity.workflow_recovery_effective_expiry_v1(a.job_id,'removal',a.expires_at))*1000)::bigint);
END $f$;


CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_jobs_page_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE actor_id uuid:=tw_identity.actor();org uuid;after_id uuid;lim integer;items jsonb:='[]';last_id uuid;n integer:=0;more boolean:=false;x record;state text;ie timestamptz;re timestamptz;as_of timestamptz;approve_recheck boolean;execute_recheck boolean;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR actor_id IS DISTINCT FROM auth.uid()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_recovery_enabled)
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['after','limit','organizationId']),false)
 OR jsonb_typeof(q->'organizationId') IS DISTINCT FROM 'string' OR jsonb_typeof(q->'after') NOT IN ('null','string')
 OR NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false)
 THEN RAISE EXCEPTION 'Recovery page denied' USING errcode='42501';END IF;
 org:=(q->>'organizationId')::uuid;after_id:=(q->>'after')::uuid;lim:=(q->>'limit')::integer;
 IF NOT tw_identity.member_of(org,actor_id) THEN RAISE EXCEPTION 'Recovery page denied' USING errcode='42501';END IF;
 FOR x IN
 SELECT a.attempt_id,a.transfer_kind,r.group_id,r.submission_id,r.field_id,r.expected_bytes,r.expires_at,
  pending.operation_id,pending.action,j.job_id,j.operator_id,j.expires_at AS inspection_expiry,
  o.job_id IS NOT NULL AS opened,e.job_id IS NOT NULL AS observed,
  m.expires_at AS removal_expiry,s.job_id IS NOT NULL AS spent,ev.job_id IS NOT NULL AS positive_removal,t.job_id IS NOT NULL AND h.remaining_bytes=0 AS settled,
  ir.job_id IS NOT NULL AS inspection_renewed,mr.job_id IS NOT NULL AS removal_renewed,
  z.owner_id=actor_id AS is_owner,
  j.operator_id=actor_id AND o.operator_session::text=auth.jwt()->>'session_id' AS original_operator_session,
  rc.job_id IS NOT NULL AS recheck_approved,rc.expires_at AS recheck_expiry,ro.job_id IS NOT NULL AS recheck_opened,
  coalesce(j.operation_id=pending.operation_id AND j.intent_digest=pending.intent_digest AND j.approved_by=z.owner_id AND j.operator_id<>z.owner_id
   AND EXISTS(SELECT 1 FROM tw_identity.memberships om JOIN tw_identity.principals op ON op.id=om.principal_id WHERE om.org_id=r.org_id AND om.principal_id=z.owner_id AND om.status='active' AND op.state='active')
   AND EXISTS(SELECT 1 FROM tw_identity.memberships mm JOIN tw_identity.principals mp ON mp.id=mm.principal_id WHERE mm.org_id=r.org_id AND mm.principal_id=j.operator_id AND mm.status='active' AND mp.state='active')
   AND coalesce(tw_identity.data_staff_role(r.org_id,r.group_id,j.operator_id) IN ('Owner','Manager'),false)
   AND tw_identity.workflow_staff_step_allowed(r.org_id,r.group_id,r.version,r.step_id,j.operator_id)
   AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 cx WHERE cx.reservation_id=r.id)
   AND EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(r.object_id,'workflow',r.id,r.destination_id,r.field_id))
   AND coalesce(tw_identity.runtime_destination_registered(r.destination_id),false)
   AND coalesce(tw_identity.physical_binding_matches(r.destination_id,r.binding_mode,r.binding_fingerprint),false),false) AS recheck_scope_ready
 FROM tw_identity.workflow_attachment_attempts_v1 a
 JOIN tw_identity.workflow_attachment_reservations r ON r.id=a.reservation_id AND r.org_id=a.org_id
 JOIN tw_identity.organizations z ON z.id=a.org_id AND z.status='active'
 JOIN tw_identity.groups g ON g.id=r.group_id AND g.org_id=r.org_id AND g.status='active'
 JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=a.attempt_id AND h.org_id=a.org_id
 JOIN tw_identity.workflow_recovery_operation_v1 pending ON pending.attempt_id=a.attempt_id
 LEFT JOIN tw_identity.workflow_recovery_jobs_v1 j ON j.attempt_id=a.attempt_id
 LEFT JOIN tw_identity.workflow_recovery_opens_v1 o ON o.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_recovery_evidence_v1 e ON e.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_recovery_rechecks_v1 rc ON rc.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_recovery_recheck_opens_v1 ro ON ro.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_removal_approvals_v1 m ON m.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_removal_spends_v1 s ON s.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_removal_evidence_v1 ev ON ev.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_removal_terminals_v1 t ON t.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_recovery_renewals_v1 ir ON ir.job_id=j.job_id AND ir.phase='inspection'
 LEFT JOIN tw_identity.workflow_recovery_renewals_v1 mr ON mr.job_id=j.job_id AND mr.phase='removal'
 WHERE a.org_id=org AND (after_id IS NULL OR a.attempt_id>after_id)
 AND r.expires_at+interval '120 seconds'<=clock_timestamp()
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p WHERE p.attempt_id=a.attempt_id)
 AND ((z.owner_id=actor_id AND (j.job_id IS NULL OR j.approved_by=actor_id))
  OR (j.operator_id=actor_id AND j.approved_by=z.owner_id
   AND coalesce(tw_identity.data_staff_role(r.org_id,r.group_id,actor_id) IN ('Owner','Manager'),false)
   AND tw_identity.workflow_staff_step_allowed(r.org_id,r.group_id,r.version,r.step_id,actor_id)))
 ORDER BY a.attempt_id LIMIT lim+1
 LOOP
  IF n=lim THEN more:=true;EXIT;END IF;
  ie:=tw_identity.workflow_recovery_effective_expiry_v1(x.job_id,'inspection',x.inspection_expiry);
  re:=tw_identity.workflow_recovery_effective_expiry_v1(x.job_id,'removal',x.removal_expiry);
  as_of:=clock_timestamp();
  state:=CASE WHEN x.settled THEN 'removed' WHEN x.positive_removal THEN 'removal-evidence-held' WHEN x.spent THEN 'removal-unconfirmed-held'
   WHEN x.removal_expiry IS NOT NULL THEN CASE WHEN re<=clock_timestamp() THEN 'removal-expired-held' ELSE 'removal-approved-held' END
   WHEN x.observed THEN 'observed-held'
   WHEN x.recheck_opened THEN 'recheck-unconfirmed-held'
   WHEN x.recheck_approved THEN CASE WHEN x.recheck_expiry<=as_of THEN 'recheck-expired-held' ELSE 'recheck-approved-held' END
   WHEN x.opened THEN 'inspection-unconfirmed-held'
   WHEN x.job_id IS NULL THEN 'awaiting-approval-held'
   WHEN ie<=clock_timestamp() THEN 'inspection-expired-held' ELSE 'approved-held' END;
  -- Advisory readiness only: command handlers recheck locked scope, exact operation,
  -- time, original session and one-use immutable rows before any provider access.
  approve_recheck:=coalesce(x.is_owner AND state='inspection-unconfirmed-held' AND x.opened AND NOT x.recheck_approved AND x.recheck_scope_ready
   AND ie+interval '120 seconds'<=as_of,false);
  execute_recheck:=coalesce(NOT x.is_owner AND state='recheck-approved-held' AND x.original_operator_session AND x.opened
   AND x.recheck_scope_ready AND x.recheck_expiry>as_of AND NOT x.recheck_opened,false);
  items:=items||jsonb_build_array(jsonb_build_object('attemptId',x.attempt_id,'jobId',x.job_id,'operationId',x.operation_id,
   'groupId',x.group_id,'submissionId',x.submission_id,'fieldId',x.field_id,'bytes',x.expected_bytes,'action',x.action,'status',state,
   'canApproveRecheck',approve_recheck,'canRecheck',execute_recheck,
   'canRenew',x.is_owner AND ((state='inspection-expired-held' AND NOT x.inspection_renewed) OR (state='removal-expired-held' AND NOT x.removal_renewed))));
  last_id:=x.attempt_id;n:=n+1;
 END LOOP;
 RETURN jsonb_build_object('organizationId',org,'items',items,'nextAfter',CASE WHEN more THEN last_id ELSE NULL END);
END $f$;


-- Existing private ACLs, signatures and hard-off gates retained. Terminal
-- evidence/settlement unchanged: same positively identified provider ID.
COMMIT;
