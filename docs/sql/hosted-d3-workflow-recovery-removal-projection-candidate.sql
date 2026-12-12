-- Closed removal/settlement projection; no new grants, provider calls or activation.
-- Depends on recheck projection and all existing terminal/evidence candidates.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$ BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g WHERE singleton
  AND NOT workflow_owner_serving_enabled AND NOT workflow_attachment_recovery_enabled AND NOT workflow_attachment_removal_enabled
  AND NOT EXISTS(SELECT 1 FROM jsonb_each(to_jsonb(g)) e WHERE e.key ~ '^workflow_.*_enabled$' AND e.value IS DISTINCT FROM 'false'::jsonb))
 OR to_regclass('tw_identity.workflow_removal_evidence_v1') IS NULL
 OR to_regprocedure('tw_identity.workflow_recovery_assigned_jobs_page_v1(jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Inactive recovery and removal prerequisites required';END IF;
END $guard$;

-- Metadata permissions are advisory. The cleanup runtime must independently
-- obtain trusted durable writer fencing and positive provider evidence.
CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_jobs_page_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE actor_id uuid:=tw_identity.actor();org uuid;after_id uuid;lim integer;items jsonb:='[]';last_id uuid;n integer:=0;more boolean:=false;x record;state text;ie timestamptz;re timestamptz;eligible boolean;can_approve boolean;can_execute boolean;removal_enabled boolean;removal_eligible boolean;can_approve_removal boolean;can_execute_removal boolean;can_settle_removal boolean;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR actor_id IS DISTINCT FROM auth.uid()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_recovery_enabled)
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['after','limit','organizationId']),false)
 OR jsonb_typeof(q->'organizationId') IS DISTINCT FROM 'string' OR jsonb_typeof(q->'after') NOT IN ('null','string')
 OR NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false)
 THEN RAISE EXCEPTION 'Recovery page denied' USING errcode='42501';END IF;
 org:=(q->>'organizationId')::uuid;after_id:=(q->>'after')::uuid;lim:=(q->>'limit')::integer;
 SELECT coalesce((SELECT workflow_attachment_removal_enabled FROM tw_identity.data_intake_gate WHERE singleton),false) INTO removal_enabled;
 IF NOT tw_identity.member_of(org,actor_id) THEN RAISE EXCEPTION 'Recovery page denied' USING errcode='42501';END IF;
 FOR x IN
 SELECT a.attempt_id,a.transfer_kind,r.group_id,r.submission_id,r.field_id,r.expected_bytes,r.expires_at,
  pending.operation_id,pending.action,j.job_id,j.operator_id,j.expires_at AS inspection_expiry,
  o.job_id IS NOT NULL AS opened,e.job_id IS NOT NULL AS observed,
  m.expires_at AS removal_expiry,s.job_id IS NOT NULL AS spent,ev.job_id IS NOT NULL AS positive_removal,t.job_id IS NOT NULL AND h.remaining_bytes=0 AS settled,
  ir.job_id IS NOT NULL AS inspection_renewed,mr.job_id IS NOT NULL AS removal_renewed,
  z.owner_id=actor_id AS is_owner,
  t.job_id IS NOT NULL AS terminal_exists,
  e.job_id IS NOT NULL AND EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 si WHERE si.destination_id=r.destination_id AND si.provider_identifier=e.provider_id AND si.workflow_attempt_id=j.attempt_id AND si.d2_attempt_id IS NULL)
   AND (pending.acknowledged_provider IS NULL OR pending.acknowledged_provider=e.provider_id)
   AND pending.action IN ('put','finish','start','part')
   AND (pending.action NOT IN ('start','part') OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_dispatch_v1 md WHERE md.attempt_id=a.attempt_id AND md.sequence=4)) AS removal_scope,
  coalesce(m.approved_by=j.approved_by AND m.operator_id=j.operator_id AND m.provider_id=e.provider_id,false) AS removal_approval_matches,
  coalesce(ev.operator_id=j.operator_id AND ev.operator_session::text=auth.jwt()->>'session_id' AND (ev.operator_id,ev.operator_session,ev.operation_id,ev.intent_digest)=(s.operator_id,s.operator_session,s.operation_id,s.intent_digest) AND ev.provider_id=m.provider_id,false) AS settlement_session_matches,
  rc.expires_at AS recheck_expiry,ro.job_id IS NOT NULL AS recheck_opened,
  coalesce(o.operator_session::text=auth.jwt()->>'session_id',false) AS original_session,
  coalesce((pending.operation_id,pending.intent_digest)=(j.operation_id,j.intent_digest),false) AS exact_operation,
  EXISTS(SELECT 1 FROM tw_identity.group_grants gg WHERE gg.org_id=r.org_id AND gg.group_id=r.group_id AND gg.principal_id=j.operator_id AND gg.preset IN ('Owner','Manager') AND (gg.preset='Owner')=(g.owner_id=j.operator_id)) AND
   tw_identity.workflow_staff_step_allowed(r.org_id,r.group_id,r.version,r.step_id,j.operator_id) IS TRUE AS operator_access,
  EXISTS(SELECT 1 FROM tw_identity.memberships cm JOIN tw_identity.principals cp ON cp.id=cm.principal_id WHERE cm.org_id=r.org_id AND cm.principal_id=j.operator_id AND cm.status='active' AND cp.state='active') AS operator_active,
  EXISTS(SELECT 1 FROM tw_identity.memberships cm JOIN tw_identity.principals cp ON cp.id=cm.principal_id WHERE cm.org_id=r.org_id AND cm.principal_id=z.owner_id AND cm.status='active' AND cp.state='active') AS owner_active,
  NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 cc WHERE cc.reservation_id=r.id) AND
   EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 si WHERE (si.object_id,si.reservation_kind,si.reservation_id,si.destination_id,si.slot_id)=(r.object_id,'workflow',r.id,r.destination_id,r.field_id)) AND
   coalesce(tw_identity.runtime_destination_registered(r.destination_id),false) AND coalesce(tw_identity.physical_binding_matches(r.destination_id,r.binding_mode,r.binding_fingerprint),false) AS scope_current
 FROM tw_identity.workflow_attachment_attempts_v1 a
 JOIN tw_identity.workflow_attachment_reservations r ON r.id=a.reservation_id AND r.org_id=a.org_id
 JOIN tw_identity.organizations z ON z.id=a.org_id AND z.status='active'
 JOIN tw_identity.groups g ON g.id=r.group_id AND g.org_id=r.org_id AND g.status='active'
 JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=a.attempt_id AND h.org_id=a.org_id
 JOIN tw_identity.workflow_recovery_operation_v1 pending ON pending.attempt_id=a.attempt_id
 LEFT JOIN tw_identity.workflow_recovery_jobs_v1 j ON j.attempt_id=a.attempt_id
 LEFT JOIN tw_identity.workflow_recovery_opens_v1 o ON o.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_recovery_evidence_v1 e ON e.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_removal_approvals_v1 m ON m.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_removal_spends_v1 s ON s.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_removal_evidence_v1 ev ON ev.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_removal_terminals_v1 t ON t.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_recovery_renewals_v1 ir ON ir.job_id=j.job_id AND ir.phase='inspection'
 LEFT JOIN tw_identity.workflow_recovery_renewals_v1 mr ON mr.job_id=j.job_id AND mr.phase='removal'
 LEFT JOIN tw_identity.workflow_recovery_rechecks_v1 rc ON rc.job_id=j.job_id
 LEFT JOIN tw_identity.workflow_recovery_recheck_opens_v1 ro ON ro.job_id=j.job_id
 WHERE a.org_id=org AND (after_id IS NULL OR a.attempt_id>after_id)
 AND r.expires_at+interval '120 seconds'<=clock_timestamp()
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p WHERE p.attempt_id=a.attempt_id AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_retirements_v1 x WHERE x.reservation_id=p.reservation_id AND x.attachment_id=p.attachment_id AND x.kind='draft-detached'))
 AND ((z.owner_id=actor_id AND (j.job_id IS NULL OR j.approved_by=actor_id))
  OR (j.operator_id=actor_id AND j.approved_by=z.owner_id
   AND EXISTS(SELECT 1 FROM tw_identity.group_grants gg WHERE gg.org_id=r.org_id AND gg.group_id=r.group_id AND gg.principal_id=actor_id AND gg.preset IN ('Owner','Manager') AND (gg.preset='Owner')=(g.owner_id=actor_id))
   AND tw_identity.workflow_staff_step_allowed(r.org_id,r.group_id,r.version,r.step_id,actor_id)))
 ORDER BY a.attempt_id LIMIT lim+1
 LOOP
  IF n=lim THEN more:=true;EXIT;END IF;
  ie:=tw_identity.workflow_recovery_effective_expiry_v1(x.job_id,'inspection',x.inspection_expiry);
  re:=tw_identity.workflow_recovery_effective_expiry_v1(x.job_id,'removal',x.removal_expiry);
  state:=CASE WHEN x.settled THEN 'removed' WHEN x.positive_removal THEN 'removal-evidence-held' WHEN x.spent THEN 'removal-unconfirmed-held'
   WHEN x.removal_expiry IS NOT NULL THEN CASE WHEN re<=clock_timestamp() THEN 'removal-expired-held' ELSE 'removal-approved-held' END
   WHEN x.observed THEN 'observed-held' WHEN x.recheck_opened THEN 'recheck-unconfirmed-held'
   WHEN x.recheck_expiry IS NOT NULL THEN CASE WHEN x.recheck_expiry<=clock_timestamp() THEN 'recheck-expired-held' ELSE 'recheck-approved-held' END
   WHEN x.opened THEN 'inspection-unconfirmed-held'
   WHEN x.job_id IS NULL THEN 'awaiting-approval-held'
   WHEN ie<=clock_timestamp() THEN 'inspection-expired-held' ELSE 'approved-held' END;
  eligible:=coalesce(x.exact_operation AND x.operator_access AND x.operator_active AND x.owner_active AND x.scope_current,false);
  can_approve:=coalesce(eligible AND x.is_owner AND state='inspection-unconfirmed-held' AND ie+interval '120 seconds'<=clock_timestamp(),false);
  can_execute:=coalesce(eligible AND NOT x.is_owner AND x.operator_id=actor_id AND x.original_session AND state='recheck-approved-held',false);
  removal_eligible:=coalesce(removal_enabled AND eligible AND x.removal_scope AND NOT x.terminal_exists,false);
  can_approve_removal:=coalesce(removal_eligible AND x.is_owner AND state='observed-held' AND x.removal_expiry IS NULL,false);
  can_execute_removal:=coalesce(removal_eligible AND NOT x.is_owner AND x.operator_id=actor_id AND x.removal_approval_matches AND state='removal-approved-held' AND NOT x.spent,false);
  can_settle_removal:=coalesce(removal_eligible AND NOT x.is_owner AND x.operator_id=actor_id AND x.removal_approval_matches AND x.settlement_session_matches AND state='removal-evidence-held',false);
  items:=items||jsonb_build_array(jsonb_build_object('attemptId',x.attempt_id,'jobId',x.job_id,'operationId',x.operation_id,
   'groupId',x.group_id,'submissionId',x.submission_id,'fieldId',x.field_id,'bytes',x.expected_bytes,'action',x.action,'status',state,
   'canApproveRecheck',can_approve,'canExecuteRecheck',can_execute,
   'canApproveRemoval',can_approve_removal,'canExecuteRemoval',can_execute_removal,'canSettleRemoval',can_settle_removal,
   'canRenew',x.is_owner AND ((state='inspection-expired-held' AND NOT x.inspection_renewed) OR (state='removal-expired-held' AND removal_eligible AND x.removal_approval_matches AND NOT x.removal_renewed AND NOT x.spent))));
  last_id:=x.attempt_id;n:=n+1;
 END LOOP;
 RETURN jsonb_build_object('organizationId',org,'items',items,'nextAfter',CASE WHEN more THEN last_id ELSE NULL END);
END $f$;

CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_assigned_jobs_page_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $page$
DECLARE v_actor uuid:=tw_identity.actor();org uuid;result jsonb;
BEGIN
 IF v_actor IS NULL OR v_actor IS DISTINCT FROM auth.uid()
 OR tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_recovery_enabled)
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['after','limit','organizationId']),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'organizationId'),false)
 OR NOT coalesce(q->'after'='null'::jsonb OR tw_identity.workflow_uuid(q->'after'),false)
 OR NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false)
 THEN RAISE EXCEPTION 'Assigned recovery page denied' USING errcode='42501';END IF;
 org:=(q->>'organizationId')::uuid;
 -- Hold the organization and caller membership/principal stable across the
 -- existing projection, so a concurrent ownership transfer cannot turn
 -- this operator-only request into the broader owner page.
 PERFORM 1 FROM tw_identity.organizations z JOIN tw_identity.memberships m ON m.org_id=z.id AND m.principal_id=v_actor
 JOIN tw_identity.principals p ON p.id=m.principal_id
 WHERE z.id=org AND z.status='active' AND z.owner_id<>v_actor AND m.status='active' AND p.state='active'
 FOR SHARE OF z,m,p;
 IF NOT FOUND THEN RAISE EXCEPTION 'Assigned recovery page denied' USING errcode='42501';END IF;
 result:=tw_identity.workflow_recovery_jobs_page_v1(q);
 -- That page restricts nonowners to the designated operator, original
 -- current owner, exact group role and step access. Fail closed on drift.
 IF result IS NULL OR result->>'organizationId' IS DISTINCT FROM org::text OR jsonb_typeof(result->'items') IS DISTINCT FROM 'array'
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(result->'items') AS item WHERE NOT coalesce(tw_identity.workflow_uuid(item->'jobId'),false)
 OR item->'canApproveRemoval' IS DISTINCT FROM 'false'::jsonb OR item->'canApproveRecheck' IS DISTINCT FROM 'false'::jsonb OR item->'canRenew' IS DISTINCT FROM 'false'::jsonb OR item->>'status' IS NOT DISTINCT FROM 'awaiting-approval-held')
 THEN RAISE EXCEPTION 'Assigned recovery projection denied' USING errcode='42501';END IF;
 RETURN result;
END $page$;

-- Fix expected key order without changing the accepted field sets.
CREATE OR REPLACE FUNCTION tw_identity.workflow_signed_removal_v1(op text,q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE expected text[];j uuid;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR tw_identity.actor() IS DISTINCT FROM auth.uid()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_removal_enabled AND workflow_attachment_recovery_enabled)
 THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 expected:=CASE op WHEN 'removalApprove' THEN ARRAY['confirm','jobId'] WHEN 'removalTarget' THEN ARRAY['jobId']
 WHEN 'removalSpend' THEN ARRAY['intentDigest','jobId','operationId']
 WHEN 'removalTerminal' THEN ARRAY['evidenceDigest','generation','intentDigest','jobId','operationId'] ELSE NULL END;
 IF expected IS NULL OR NOT coalesce(tw_identity.workflow_exact_keys(q,expected),false)
 OR EXISTS(SELECT 1 FROM jsonb_each(q) x WHERE CASE WHEN x.key='confirm' THEN x.value IS DISTINCT FROM 'true'::jsonb ELSE jsonb_typeof(x.value) IS DISTINCT FROM 'string' END)
 OR q->>'jobId'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 THEN RAISE EXCEPTION 'Removal command denied' USING errcode='42501';END IF;
 j:=(q->>'jobId')::uuid;
 IF op IN ('removalSpend','removalTerminal') AND (q->>'operationId'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' OR q->>'intentDigest'!~'^[a-f0-9]{64}$')
 THEN RAISE EXCEPTION 'Removal intent denied';END IF;
 CASE op
 WHEN 'removalApprove' THEN RETURN tw_identity.workflow_removal_approve_v1(j,true);
 WHEN 'removalTarget' THEN RETURN tw_identity.workflow_removal_target_v1(j);
 WHEN 'removalSpend' THEN RETURN to_jsonb(tw_identity.workflow_removal_spend_v1(j,(q->>'operationId')::uuid,q->>'intentDigest'));
 WHEN 'removalTerminal' THEN
  IF q->>'generation'!~'^[A-Za-z0-9._-]{1,512}$' OR q->>'evidenceDigest'!~'^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'Removal evidence denied';END IF;
  RETURN to_jsonb(tw_identity.workflow_removal_terminal_v1(j,(q->>'operationId')::uuid,q->>'intentDigest',q->>'generation',q->>'evidenceDigest'));
 ELSE RAISE EXCEPTION 'Removal command denied';
 END CASE;
END $f$;

CREATE OR REPLACE FUNCTION tw_identity.workflow_removal_evidence_command_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['evidenceDigest','generation','intentDigest','jobId','operationId']),false)
 OR EXISTS(SELECT 1 FROM jsonb_each(q) x WHERE jsonb_typeof(x.value) IS DISTINCT FROM 'string')
 OR q->>'intentDigest'!~'^[a-f0-9]{64}$' OR q->>'evidenceDigest'!~'^[a-f0-9]{64}$' OR q->>'generation'!~'^[A-Za-z0-9._-]{1,512}$'
 THEN RAISE EXCEPTION 'Invalid removal evidence';END IF;
 RETURN to_jsonb(tw_identity.workflow_removal_record_evidence_v1((q->>'jobId')::uuid,(q->>'operationId')::uuid,q->>'intentDigest',q->>'generation',q->>'evidenceDigest'));
END $f$;

-- Confirm the canonical terminal and zero remaining completion reserve
-- before returning success. No provider operation is performed by settlement.
CREATE OR REPLACE FUNCTION tw_identity.workflow_removal_terminal_v1(p_job uuid,p_operation uuid,p_intent text,p_generation text,p_evidence text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_removal_approvals_v1%rowtype;s tw_identity.workflow_removal_spends_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_removal_scope_v1(p_job);
 SELECT * INTO STRICT a FROM tw_identity.workflow_removal_approvals_v1 WHERE job_id=p_job FOR UPDATE;
 SELECT * INTO STRICT s FROM tw_identity.workflow_removal_spends_v1 WHERE job_id=p_job;
 IF a.operator_id IS DISTINCT FROM tw_identity.actor() OR s.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id'
 OR (s.operation_id,s.intent_digest,a.provider_id) IS DISTINCT FROM (p_operation,p_intent,p_generation)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_removal_evidence_v1 e WHERE (e.job_id,e.operation_id,e.intent_digest,e.provider_id,e.evidence_digest)=(p_job,p_operation,p_intent,p_generation,p_evidence))
 THEN RAISE EXCEPTION 'Removal evidence denied';END IF;
 INSERT INTO tw_identity.workflow_removal_terminals_v1(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id,operator_id,operator_session,operation_id,intent_digest,evidence_digest)
 VALUES(a.job_id,a.attempt_id,a.org_id,r.id,r.destination_id,a.provider_id,s.operator_id,s.operator_session,s.operation_id,s.intent_digest,p_evidence);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=t.attempt_id AND h.org_id=t.org_id AND h.remaining_bytes=0 WHERE t.job_id=p_job) THEN RAISE EXCEPTION 'Removal settlement unconfirmed';END IF;
 RETURN true;
END $f$;

CREATE OR REPLACE FUNCTION tw_identity.workflow_removal_settle_evidence_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE e tw_identity.workflow_removal_evidence_v1%rowtype;j tw_identity.workflow_recovery_jobs_v1%rowtype;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['confirm','jobId']),false) OR q->'confirm' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Confirmation required';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=(q->>'jobId')::uuid FOR UPDATE;
 PERFORM tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 SELECT * INTO STRICT e FROM tw_identity.workflow_removal_evidence_v1 WHERE job_id=j.job_id;
 IF e.operator_id IS DISTINCT FROM tw_identity.actor() OR e.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id' THEN RAISE EXCEPTION 'Settlement denied';END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=t.attempt_id AND h.org_id=t.org_id AND h.remaining_bytes=0 WHERE t.job_id=j.job_id) THEN
  PERFORM tw_identity.workflow_removal_terminal_v1(e.job_id,e.operation_id,e.intent_digest,e.provider_id,e.evidence_digest);
 END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=t.attempt_id AND h.org_id=t.org_id AND h.remaining_bytes=0 WHERE t.job_id=j.job_id) THEN RAISE EXCEPTION 'Removal settlement unconfirmed';END IF;
 RETURN jsonb_build_object('jobId',j.job_id,'status','removed');
END $f$;
COMMIT;
