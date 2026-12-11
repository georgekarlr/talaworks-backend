-- Inactive source candidate. No grant, migration execution or gate activation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_multipart_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_transfer_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR to_regprocedure('tw_identity.workflow_multipart_publish_v1(jsonb,uuid,text,text,uuid,text,bigint,text,text)') IS NULL
 THEN RAISE EXCEPTION 'Inactive multipart serving prerequisites required';END IF;
END $guard$;
CREATE OR REPLACE FUNCTION tw_identity.workflow_signed_reserve_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE s jsonb;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR tw_identity.actor() IS DISTINCT FROM auth.uid()
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['scope','requestKey','bytes','mime','sha256']),false)
 THEN RAISE EXCEPTION 'Workflow reservation denied' USING errcode='42501';END IF;
 s:=q->'scope';
 IF NOT coalesce(tw_identity.workflow_exact_keys(s,ARRAY['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','fieldId','visitRevision','stepRevision','submissionRevision']),false)
 OR NOT coalesce(tw_identity.workflow_integer(q->'bytes',1,10485760),false)
 OR NOT coalesce(tw_identity.workflow_integer(s->'visitRevision',1,2147483644),false)
 OR NOT coalesce(tw_identity.workflow_integer(s->'stepRevision',1,2147483646),false)
 OR NOT coalesce(tw_identity.workflow_integer(s->'submissionRevision',1,2147483644),false)
 THEN RAISE EXCEPTION 'Workflow reservation invalid' USING errcode='22023';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 IF (q->>'bytes')::bigint>5000000 THEN
  PERFORM 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_multipart_enabled AND workflow_attachment_transfers_enabled AND workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Multipart reservation unavailable' USING errcode='42501';END IF;
 END IF;
 RETURN tw_identity.workflow_reserve_attachment((s->>'organizationId')::uuid,(s->>'groupId')::uuid,(s->>'applicationId')::uuid,(s->>'visitId')::uuid,
 (s->>'stepInstanceId')::uuid,(s->>'submissionId')::uuid,(s->>'visitRevision')::integer,(s->>'stepRevision')::integer,(s->>'submissionRevision')::integer,
 (s->>'fieldId')::uuid,(q->>'requestKey')::uuid,(q->>'bytes')::bigint,q->>'mime',q->>'sha256');
END $f$;

CREATE OR REPLACE FUNCTION tw_identity.workflow_private_resolve_destination_v1(p_request jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $resolve$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;
 v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;
 u tw_identity.workflow_submission_units%rowtype;p tw_identity.workflow_attachment_publications_v1%rowtype;
 d tw_identity.attachment_destinations%rowtype;expected jsonb;c jsonb;visibility jsonb;published boolean;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR tw_identity.actor() IS DISTINCT FROM auth.uid()
 OR jsonb_typeof(p_request) IS DISTINCT FROM 'object' OR jsonb_typeof(p_request->'reservationId') IS DISTINCT FROM 'string'
 THEN RAISE EXCEPTION 'Workflow destination unavailable' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 PERFORM 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_transfers_enabled AND workflow_attachment_ownership_enabled AND workflow_attachment_reservations_enabled FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow destination unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=(p_request->>'reservationId')::uuid AND applicant_id=auth.uid();
 expected:=jsonb_build_object('reservationId',r.id,'scope',jsonb_build_object(
 'organizationId',r.org_id,'groupId',r.group_id,'applicationId',r.application_id,'visitId',r.visit_id,
 'stepInstanceId',r.step_instance_id,'submissionId',r.submission_id,'fieldId',r.field_id,
 'visitRevision',r.visit_revision::bigint+1,'stepRevision',r.step_revision,'submissionRevision',r.submission_revision::bigint+1));
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 c WHERE c.reservation_id=r.id) THEN RAISE EXCEPTION 'Workflow reservation cancelled' USING errcode='42501';END IF;
 IF p_request IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Workflow destination scope denied' USING errcode='42501';END IF;
 v:=tw_identity.workflow_visit_context(r.org_id,r.group_id,r.application_id,r.visit_id,'applicant');
 SELECT * INTO STRICT s FROM tw_identity.workflow_step_instances WHERE id=r.step_instance_id AND visit_id=v.id FOR UPDATE;
 SELECT * INTO STRICT u FROM tw_identity.workflow_submission_units WHERE id=r.submission_id AND visit_id=v.id AND step_instance_id=s.id FOR UPDATE;
 SELECT * INTO p FROM tw_identity.workflow_attachment_publications_v1 WHERE reservation_id=r.id AND org_id=r.org_id;
 published:=FOUND;
 IF published THEN
  IF NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1 a WHERE a.attempt_id=p.attempt_id AND a.actor_id=auth.uid() AND a.session_id::text=auth.jwt()->>'session_id')
  OR (v.revision,s.revision,u.revision) IS DISTINCT FROM (p.visit_revision,p.step_revision,p.submission_revision)
  THEN RAISE EXCEPTION 'Workflow receipt scope changed' USING errcode='42501';END IF;
 ELSE
  IF r.expires_at<=clock_timestamp() OR (v.revision::bigint,s.revision,u.revision::bigint) IS DISTINCT FROM (r.visit_revision::bigint+1,r.step_revision,r.submission_revision::bigint+1)
  THEN RAISE EXCEPTION 'Workflow reservation scope changed' USING errcode='42501';END IF;
 END IF;
 IF u.state NOT IN ('awaiting_submission','draft') OR (u.kind='primary' AND s.state<>'awaiting_submission') OR (u.kind='additional' AND s.state<>'in_review')
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_reservation_receipts WHERE reservation_id=r.id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_versions w WHERE (w.org_id,w.group_id,w.version,w.attachment_destination_id)=(r.org_id,r.group_id,r.version,r.destination_id) AND w.sealed_at IS NOT NULL)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(r.object_id,'workflow',r.id,r.destination_id,r.field_id))
 THEN RAISE EXCEPTION 'Workflow reservation unavailable' USING errcode='42501';END IF;
 c:=tw_identity.workflow_unit_condition_context(u);
 IF c IS NOT NULL THEN
  visibility:=tw_identity.workflow_unit_visibility(u,u.answers,false);
  IF NOT coalesce((visibility->'visibleFieldIds') ? r.field_id::text,false) THEN RAISE EXCEPTION 'Workflow field hidden' USING errcode='42501';END IF;
 END IF;
 SELECT * INTO STRICT d FROM tw_identity.attachment_destinations WHERE (org_id,group_id,id)=(r.org_id,r.group_id,r.destination_id) AND enabled AND verified_at IS NOT NULL FOR SHARE;
 IF d.mode IS DISTINCT FROM r.binding_mode OR NOT coalesce(tw_identity.runtime_destination_registered(d.id),false)
 OR NOT coalesce(tw_identity.physical_binding_matches(d.id,r.binding_mode,r.binding_fingerprint),false)
 THEN RAISE EXCEPTION 'Workflow destination unavailable' USING errcode='42501';END IF;
 RETURN jsonb_build_object('destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint);
END $resolve$;

-- Previously committed reads retain their independent authorized read gate.
-- Existing 5 MB single claim/dispatch scope is unchanged. No new ACL.
COMMIT;
