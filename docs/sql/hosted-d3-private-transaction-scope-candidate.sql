-- Source-only closed scope validator for future D3-specific signed transactions.
-- No public wrapper, signer registration, grant, credential, mutation or release.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_transfer_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_dispatch_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_observations_v1)
 OR to_regprocedure('tw_attachment_http_private.user_storage_context_ok()') IS NULL
 OR to_regprocedure('tw_identity.storage_lock_budget_v2()') IS NULL
 THEN RAISE EXCEPTION 'Inactive workflow transaction prerequisites required';END IF;
END $preflight$;

-- Future private wrapper must independently validate the exact D3 operation
-- signature, nonce and payload before invoking this validator. The existing
-- generic transaction context alone does not authorize a D3 operation.
-- Keep all external EXECUTE revoked and the hard-off constraint intact.
CREATE FUNCTION tw_identity.workflow_attachment_transaction_scope_v1(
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
 OR r.expires_at<=clock_timestamp() OR r.expected_bytes>5000000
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
REVOKE ALL ON FUNCTION tw_identity.workflow_attachment_transaction_scope_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,integer,uuid,uuid,uuid,uuid,text,text)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
COMMIT;
