-- Inactive D3 recheck projection and exact-key corrections. Apply after assigned inspection candidate only in reviewed isolated environment.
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
 OR to_regprocedure('tw_identity.workflow_recovery_assigned_jobs_page_v1(jsonb)') IS NULL
 OR to_regclass('tw_identity.workflow_recovery_rechecks_v1') IS NULL
 THEN RAISE EXCEPTION 'Inactive assigned inspection prerequisites required'; END IF;
END $guard$;

-- Filter roster candidates by explicit current group grant before calling the canonical throwing authorization helper.
-- Nonmembers, unrelated organization members and revoked grants are omitted, not treated as fatal roster errors.
CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_operators_page_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $page$
DECLARE v_owner uuid:=tw_identity.actor();org uuid;aid uuid;opid uuid;after_id uuid;lim integer;
 a tw_identity.workflow_attachment_attempts_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;
 pending jsonb;x record;items jsonb:='[]';n integer:=0;last_id uuid;more boolean:=false;
BEGIN
 IF v_owner IS NULL OR v_owner IS DISTINCT FROM auth.uid()
 OR tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_owner_serving_enabled AND workflow_attachment_recovery_enabled)
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['after','attemptId','limit','operationId','organizationId']),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'organizationId'),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'attemptId'),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'operationId'),false)
 OR NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false)
 OR NOT coalesce(q->'after'='null'::jsonb OR tw_identity.workflow_uuid(q->'after'),false)
 THEN RAISE EXCEPTION 'Recovery operator discovery denied' USING errcode='42501';END IF;
 org:=(q->>'organizationId')::uuid;aid:=(q->>'attemptId')::uuid;opid:=(q->>'operationId')::uuid;
 after_id:=(q->>'after')::uuid;lim:=(q->>'limit')::integer;
 PERFORM tw_identity.storage_lock_budget_v2();
 PERFORM 1 FROM tw_identity.organizations z JOIN tw_identity.memberships m ON m.org_id=z.id AND m.principal_id=z.owner_id
 JOIN tw_identity.principals p ON p.id=z.owner_id
 WHERE z.id=org AND z.status='active' AND z.owner_id=v_owner AND m.status='active' AND p.state='active'
 FOR SHARE OF z,m,p;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recovery operator discovery denied' USING errcode='42501';END IF;
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=aid AND org_id=org FOR UPDATE;
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=a.reservation_id AND org_id=org FOR UPDATE;
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_jobs_v1 j WHERE j.attempt_id=aid)
 OR r.expires_at+interval '120 seconds'>clock_timestamp()
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p WHERE p.attempt_id=aid AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_retirements_v1 t WHERE t.reservation_id=p.reservation_id AND t.attachment_id=p.attachment_id AND t.kind='draft-detached'))
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 c WHERE c.reservation_id=r.id)
 THEN RAISE EXCEPTION 'Recovery operator discovery denied' USING errcode='42501';END IF;
 pending:=tw_identity.workflow_recovery_pending_v1(aid);
 IF pending->>'operationId' IS DISTINCT FROM opid::text THEN RAISE EXCEPTION 'Recovery operation changed' USING errcode='40001';END IF;
 FOR x IN SELECT m.principal_id,gg.preset AS role
  FROM tw_identity.memberships m JOIN tw_identity.principals p ON p.id=m.principal_id
  JOIN tw_identity.group_grants gg ON gg.org_id=m.org_id AND gg.group_id=r.group_id AND gg.principal_id=m.principal_id
  JOIN tw_identity.groups g ON g.org_id=gg.org_id AND g.id=gg.group_id AND g.status='active'
  WHERE m.org_id=org AND m.status='active' AND p.state='active' AND m.principal_id<>v_owner
  AND (after_id IS NULL OR m.principal_id>after_id)
  AND gg.preset IN ('Owner','Manager') AND (gg.preset='Owner')=(g.owner_id=m.principal_id)
  AND tw_identity.workflow_staff_step_allowed(org,r.group_id,r.version,r.step_id,m.principal_id) IS TRUE
  ORDER BY m.principal_id LIMIT lim+1
 LOOP
  -- Reuse the exact approval authorization, including physical binding,
  -- object identity, completion hold and group checks. Any failure denies the page.
  PERFORM tw_identity.workflow_recovery_scope_v1(aid,v_owner,x.principal_id);
  IF n=lim THEN more:=true;EXIT;END IF;
  items:=items||jsonb_build_array(jsonb_build_object('principalId',x.principal_id,'role',x.role));
  last_id:=x.principal_id;n:=n+1;
 END LOOP;
 RETURN jsonb_build_object('organizationId',org,'attemptId',aid,'operationId',opid,'items',items,'nextAfter',CASE WHEN more THEN last_id ELSE NULL END);
END $page$;

-- Same signed routes; exact response adds role-specific recheck affordances.
-- Never disclose original session ID, assertion, or provider evidence.
CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_jobs_page_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE actor_id uuid:=tw_identity.actor();org uuid;after_id uuid;lim integer;items jsonb:='[]';last_id uuid;n integer:=0;more boolean:=false;x record;state text;ie timestamptz;re timestamptz;eligible boolean;can_approve boolean;can_execute boolean;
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
  items:=items||jsonb_build_array(jsonb_build_object('attemptId',x.attempt_id,'jobId',x.job_id,'operationId',x.operation_id,
   'groupId',x.group_id,'submissionId',x.submission_id,'fieldId',x.field_id,'bytes',x.expected_bytes,'action',x.action,'status',state,
   'canApproveRecheck',can_approve,'canExecuteRecheck',can_execute,
   'canRenew',x.is_owner AND ((state='inspection-expired-held' AND NOT x.inspection_renewed) OR (state='removal-expired-held' AND NOT x.removal_renewed))));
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
 OR item->'canApproveRecheck' IS DISTINCT FROM 'false'::jsonb OR item->'canRenew' IS DISTINCT FROM 'false'::jsonb OR item->>'status' IS NOT DISTINCT FROM 'awaiting-approval-held')
 THEN RAISE EXCEPTION 'Assigned recovery projection denied' USING errcode='42501';END IF;
 RETURN result;
END $page$;

CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_recheck_approve_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;deadline timestamptz;op jsonb;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['confirm','jobId']),false) OR q->'confirm' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Confirmation required';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=(q->>'jobId')::uuid FOR UPDATE;
 PERFORM tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 op:=tw_identity.workflow_recovery_pending_v1(j.attempt_id);
 IF j.approved_by IS DISTINCT FROM tw_identity.actor() OR (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR tw_identity.workflow_recovery_effective_expiry_v1(j.job_id,'inspection',j.expires_at)+interval '120 seconds'>clock_timestamp()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_opens_v1 WHERE job_id=j.job_id)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_rechecks_v1 WHERE job_id=j.job_id)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_evidence_v1 WHERE job_id=j.job_id)
 THEN RAISE EXCEPTION 'Recheck unavailable';END IF;
 deadline:=clock_timestamp()+interval '9 minutes';
 INSERT INTO tw_identity.workflow_recovery_rechecks_v1(job_id,org_id,approved_by,expires_at) VALUES(j.job_id,j.org_id,j.approved_by,deadline);
 RETURN jsonb_build_object('jobId',j.job_id,'status','recheck-approved-held');
END $f$;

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
COMMIT;
