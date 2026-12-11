-- Inactive source only. No external EXECUTE, grants, routes or provider activity.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_attachment_publications_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_completion_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 THEN RAISE EXCEPTION 'Inactive workflow attachment read prerequisites required';END IF;
END $guard$;
ALTER TABLE tw_identity.data_intake_gate
 ADD COLUMN workflow_attachment_reads_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_attachment_reads_review_only_v1 CHECK(NOT workflow_attachment_reads_enabled);

-- Authorize exact unit and field using current access, even for history.
-- Staff never receives draft or cancelled attachment metadata.
CREATE FUNCTION tw_identity.workflow_attachment_read_unit_v1(
 p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,
 p_field uuid,p_access text,p_history boolean,p_revision integer
) RETURNS tw_identity.workflow_submission_units
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $scope$
DECLARE v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;
 u tw_identity.workflow_submission_units%rowtype;w tw_identity.workflow_versions%rowtype;
 f tw_identity.workflow_forms%rowtype;c jsonb;visibility jsonb;p jsonb;
BEGIN
 PERFORM 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_reads_enabled FOR SHARE;
 IF NOT FOUND OR p_history IS NULL OR p_access IS NULL OR p_access NOT IN ('applicant','staff') OR p_revision IS NULL
 THEN RAISE EXCEPTION 'Workflow attachment read unavailable' USING errcode='42501';END IF;
 IF p_history THEN v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 ELSE v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,p_access);END IF;
 SELECT * INTO STRICT s FROM tw_identity.workflow_step_instances WHERE visit_id=v.id AND id=p_step FOR UPDATE;
 IF p_access='staff' THEN PERFORM tw_identity.workflow_require_staff_step(v,s);END IF;
 SELECT * INTO STRICT u FROM tw_identity.workflow_submission_units WHERE visit_id=v.id AND step_instance_id=s.id AND id=p_unit FOR UPDATE;
 IF u.revision IS DISTINCT FROM p_revision OR u.state NOT IN ('awaiting_submission','draft','submitted','accepted')
 OR (u.state NOT IN ('submitted','accepted') AND (p_access='staff' OR p_history OR v.state<>'active'))
 THEN RAISE EXCEPTION 'Workflow attachment read scope unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT w FROM tw_identity.workflow_versions WHERE (org_id,group_id,version)=(u.org_id,u.group_id,u.version) AND sealed_at IS NOT NULL AND attachment_destination_id IS NOT NULL;
 SELECT * INTO STRICT f FROM tw_identity.workflow_forms WHERE (org_id,group_id,version,step_id,id,purpose)=(u.org_id,u.group_id,u.version,u.step_id,u.form_id,u.kind);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(f.definition->'fields') e WHERE e.value->>'id'=p_field::text AND e.value->>'type'='attachment')
 THEN RAISE EXCEPTION 'Workflow field unavailable' USING errcode='42501';END IF;
 -- Recompute visibility only to check the immutable snapshot for completed
 -- units; never require the completion gate simply to read history.
 c:=tw_identity.workflow_unit_condition_context(u);
 IF c IS NULL THEN
  SELECT jsonb_build_object('visibleFieldIds',coalesce(jsonb_agg(e.value->'id' ORDER BY e.pos),'[]'::jsonb),'hiddenFieldIds','[]'::jsonb)
  INTO visibility FROM jsonb_array_elements(f.definition->'fields') WITH ORDINALITY e(value,pos);
 ELSE
  p:=tw_identity.workflow_condition_projection(c->'form',c->'conditions',c->'routeIds',u.answers);
  IF p->'answers' IS DISTINCT FROM u.answers THEN RAISE EXCEPTION 'Hidden answers unavailable' USING errcode='42501';END IF;
  visibility:=jsonb_build_object('visibleFieldIds',p->'visibleFieldIds','hiddenFieldIds',p->'hiddenFieldIds');
 END IF;
 IF u.state IN ('submitted','accepted') THEN
  IF u.submitted_visibility IS DISTINCT FROM visibility THEN RAISE EXCEPTION 'Workflow snapshot unavailable' USING errcode='42501';END IF;
  visibility:=u.submitted_visibility;
 END IF;
 IF NOT coalesce((visibility->'visibleFieldIds') ? p_field::text,false)
 THEN RAISE EXCEPTION 'Workflow field unavailable' USING errcode='42501';END IF;
 RETURN u;
END $scope$;

-- Private row projection only, not independently authorized. Exact immutable
-- chain matches the completion validator. No reservation-only records.
CREATE FUNCTION tw_identity.workflow_attachment_read_rows_v1(u tw_identity.workflow_submission_units,p_field uuid)
RETURNS TABLE(attachment_id uuid,destination_id uuid,binding_mode text,binding_fingerprint text,object_id uuid,generation text,bytes bigint,mime text,sha256 text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $rows$
 SELECT pub.attachment_id,r.destination_id,r.binding_mode,r.binding_fingerprint,r.object_id,o.generation,r.expected_bytes,r.expected_mime,r.expected_sha256
 FROM tw_identity.workflow_attachment_publications_v1 pub
 JOIN tw_identity.workflow_attachment_reservations r ON r.id=pub.reservation_id AND r.org_id=pub.org_id
 JOIN tw_identity.workflow_attachment_attempts_v1 a ON a.attempt_id=pub.attempt_id AND a.reservation_id=r.id AND a.org_id=r.org_id
 JOIN tw_identity.workflow_attachment_observations_v1 o ON o.attempt_id=a.attempt_id AND o.org_id=a.org_id AND o.operation_id=pub.operation_id AND o.generation=pub.generation AND o.destination_id=r.destination_id
 JOIN tw_identity.storage_generation_identity_v1 i ON i.destination_id=r.destination_id AND i.provider_identifier=o.generation AND i.workflow_attempt_id=a.attempt_id
 JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=a.attempt_id AND h.org_id=a.org_id AND h.remaining_bytes=0
 JOIN tw_identity.workflow_attachment_reservation_receipts rr ON rr.reservation_id=r.id
 JOIN tw_identity.workflow_versions w ON (w.org_id,w.group_id,w.version,w.attachment_destination_id)=(r.org_id,r.group_id,r.version,r.destination_id) AND w.sealed_at IS NOT NULL
 JOIN tw_identity.workflow_forms f ON (f.org_id,f.group_id,f.version,f.step_id,f.id,f.purpose)=(u.org_id,u.group_id,u.version,u.step_id,u.form_id,u.kind)
 CROSS JOIN LATERAL jsonb_array_elements(f.definition->'fields') field
 WHERE (r.org_id,r.group_id,r.version,r.visit_id,r.step_id,r.step_instance_id,r.submission_id,r.form_id)
 =(u.org_id,u.group_id,u.version,u.visit_id,u.step_id,u.step_instance_id,u.id,u.form_id)
 AND r.field_id=p_field AND field.value->>'id'=p_field::text AND field.value->>'type'='attachment'
 AND coalesce(field.value->'allowedMimeTypes' ? r.expected_mime,false)
 AND (field.value->>'maxBytes' IS NULL OR r.expected_bytes<=(field.value->>'maxBytes')::bigint)
 AND pub.submission_revision<=u.revision
$rows$;
CREATE FUNCTION tw_identity.workflow_attachment_page_v1(
 p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,
 p_field uuid,p_access text,p_history boolean,p_revision integer,p_after uuid,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $page$
DECLARE u tw_identity.workflow_submission_units%rowtype;row_data record;items jsonb:='[]';lim integer;n integer:=0;last_id uuid;more boolean:=false;
BEGIN
 lim:=tw_identity.workflow_page_limit(p_limit);
 u:=tw_identity.workflow_attachment_read_unit_v1(p_org,p_group,p_application,p_visit,p_step,p_unit,p_field,p_access,p_history,p_revision);
 FOR row_data IN SELECT x.attachment_id,x.bytes,x.mime FROM tw_identity.workflow_attachment_read_rows_v1(u,p_field) x
 WHERE p_after IS NULL OR x.attachment_id>p_after ORDER BY x.attachment_id LIMIT lim+1 LOOP
  IF n=lim THEN more:=true;EXIT;END IF;
  items:=items||jsonb_build_array(jsonb_build_object('attachmentId',row_data.attachment_id,'fieldId',p_field,'bytes',row_data.bytes,'mime',row_data.mime,'state','committed'));
  n:=n+1;last_id:=row_data.attachment_id;
 END LOOP;
 RETURN jsonb_build_object('submissionId',u.id,'fieldId',p_field,'submissionRevision',u.revision,'items',items,'nextAfter',CASE WHEN more THEN last_id ELSE NULL END);
END $page$;

-- Internal target only. Never serialize this to the browser. Fresh
-- descriptor and binding checks on each read; no fallback destination.
CREATE FUNCTION tw_identity.workflow_attachment_download_target_v1(
 p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,
 p_field uuid,p_access text,p_history boolean,p_revision integer,p_attachment uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $target$
DECLARE u tw_identity.workflow_submission_units%rowtype;x record;
BEGIN
 u:=tw_identity.workflow_attachment_read_unit_v1(p_org,p_group,p_application,p_visit,p_step,p_unit,p_field,p_access,p_history,p_revision);
 SELECT * INTO STRICT x FROM tw_identity.workflow_attachment_read_rows_v1(u,p_field) a WHERE a.attachment_id=p_attachment;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.attachment_destinations d WHERE (d.org_id,d.group_id,d.id,d.mode)=(u.org_id,u.group_id,x.destination_id,x.binding_mode) AND d.enabled AND d.verified_at IS NOT NULL)
 OR NOT coalesce(tw_identity.runtime_destination_registered(x.destination_id),false)
 OR NOT coalesce(tw_identity.physical_binding_matches(x.destination_id,x.binding_mode,x.binding_fingerprint),false)
 THEN RAISE EXCEPTION 'Workflow destination unavailable' USING errcode='42501';END IF;
 RETURN jsonb_build_object('submissionId',u.id,'fieldId',p_field,'submissionRevision',u.revision,
 'attachmentId',x.attachment_id,'destinationId',x.destination_id,'mode',x.binding_mode,'fingerprint',x.binding_fingerprint,
 'objectId',x.object_id,'generation',x.generation,'bytes',x.bytes,'mime',x.mime,'sha256',x.sha256);
END $target$;
REVOKE ALL ON FUNCTION
 tw_identity.workflow_attachment_read_unit_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,boolean,integer),
 tw_identity.workflow_attachment_read_rows_v1(tw_identity.workflow_submission_units,uuid),
 tw_identity.workflow_attachment_page_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,boolean,integer,uuid,integer),
 tw_identity.workflow_attachment_download_target_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,boolean,integer,uuid)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
COMMIT;
