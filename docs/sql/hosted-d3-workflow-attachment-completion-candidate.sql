-- Inactive D3 form-state candidate. No live migration, grant, admission
-- relaxation, provider activity, object deletion or capacity release.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_versions,
 tw_identity.workflow_submission_units,tw_identity.workflow_attachment_reservations,
 tw_identity.workflow_attachment_publications_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_transfer_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_binding_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_versions WHERE attachment_destination_id IS NOT NULL)
 THEN RAISE EXCEPTION 'Inactive D3 form validation prerequisites required';END IF;
END $preflight$;
ALTER TABLE tw_identity.data_intake_gate
 ADD COLUMN workflow_attachment_completion_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_attachment_completion_review_only_v1 CHECK(NOT workflow_attachment_completion_enabled);
-- Preserve the original generic scalar and conditional validators. This
-- private variant takes only a server-derived meaningful-publication flag.
create function tw_identity.workflow_validate_bound_scalar_answers_v1(p_form jsonb,p_answers jsonb,p_complete boolean,p_has_visible_publication boolean) returns void
language plpgsql set search_path='' as $$
declare f jsonb;x jsonb;k text;kind text;item jsonb;seen text[];value_text text;d date;meaningful boolean:=p_has_visible_publication;
begin
 perform tw_identity.workflow_validate_form(p_form);
 if p_complete is null or p_has_visible_publication is null or jsonb_typeof(p_answers) is distinct from 'object' or octet_length(p_answers::text)>12000 then raise exception 'Invalid answers' using errcode='22023';end if;
 if exists(select 1 from jsonb_object_keys(p_answers) as answer(key) where not exists(select 1 from jsonb_array_elements(p_form->'fields') as field(f) where field.f->>'id'=answer.key and field.f->>'type'<>'attachment')) then raise exception 'Unknown answer field' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(p_form->'fields') loop
  k:=f->>'id';kind:=f->>'type';x:=p_answers->k;
  if kind='attachment' then
   -- Attachment count/policy is validated by the row-scoped helper.
   continue;
  end if;
  if x is null or x='null'::jsonb then
   if p_complete and (f->>'required')::boolean then raise exception 'Required answer missing' using errcode='22023';end if;
   continue;
  end if;
  if kind in ('short_text','long_text') then
   if not tw_identity.workflow_text(x,case when kind='short_text' then 200 else 2000 end,false) then raise exception 'Invalid text answer' using errcode='22023';end if;
   if (x#>>'{}') ~ '[^[:space:]]' then meaningful:=true;
   elsif p_complete and (f->>'required')::boolean then raise exception 'Required answer missing' using errcode='22023';end if;
  elsif kind='number' then
   if jsonb_typeof(x) is distinct from 'number' then raise exception 'Invalid number' using errcode='22023';end if;
   if abs((x#>>'{}')::numeric)>1000000000000 then raise exception 'Number outside supported range' using errcode='22023';end if;
   meaningful:=true;
  elsif kind='date' then
   if jsonb_typeof(x) is distinct from 'string' or (x#>>'{}') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid date' using errcode='22023';end if;
   begin
    d:=(x#>>'{}')::date;
    if to_char(d,'YYYY-MM-DD')<>(x#>>'{}') then raise exception 'Invalid date' using errcode='22023';end if;
   exception when invalid_datetime_format or datetime_field_overflow then raise exception 'Invalid date' using errcode='22023';end;
   meaningful:=true;
  elsif kind='select' then
   if not tw_identity.workflow_uuid(x) or not exists(select 1 from jsonb_array_elements(f->'options') as o(v) where o.v->>'id'=x#>>'{}') then raise exception 'Invalid choice' using errcode='22023';end if;
   meaningful:=true;
  elsif kind='checkboxes' then
   if jsonb_typeof(x) is distinct from 'array' then raise exception 'Invalid choices' using errcode='22023';end if;
   seen:='{}';
   for item in select value from jsonb_array_elements(x) loop
    value_text:=item#>>'{}';
    if not tw_identity.workflow_uuid(item) or value_text=any(seen) or not exists(select 1 from jsonb_array_elements(f->'options') as o(v) where o.v->>'id'=value_text) then raise exception 'Invalid choice' using errcode='22023';end if;
    seen:=array_append(seen,value_text);
   end loop;
   if cardinality(seen)>0 then meaningful:=true;
   elsif p_complete and (f->>'required')::boolean then raise exception 'Required answer missing' using errcode='22023';end if;
  else raise exception 'Unsupported answer' using errcode='22023';end if;
 end loop;
 if p_complete and not meaningful then raise exception 'Meaningful submission required' using errcode='22023';end if;
end $$;

-- Internal canonical unit validation, invoked by existing save and child
-- guard via workflow_unit_visibility. No caller-provided attachment IDs,
-- counts, MIME evidence or completion boolean derived from browser claims.
CREATE FUNCTION tw_identity.workflow_bound_unit_validation_v1(
 u tw_identity.workflow_submission_units,p_answers jsonb,p_complete boolean
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $bound$
DECLARE w tw_identity.workflow_versions%rowtype;f tw_identity.workflow_forms%rowtype;
 c jsonb;p jsonb;projected jsonb;visible jsonb;hidden jsonb;field jsonb;
 n bigint;meaningful boolean:=false;
BEGIN
 IF p_complete IS NULL THEN RAISE EXCEPTION 'Invalid completion flag' USING errcode='22023';END IF;
 SELECT * INTO STRICT w FROM tw_identity.workflow_versions WHERE (org_id,group_id,version)=(u.org_id,u.group_id,u.version) AND sealed_at IS NOT NULL;
 IF w.attachment_destination_id IS NULL THEN RAISE EXCEPTION 'Bound workflow required' USING errcode='42501';END IF;
 SELECT * INTO STRICT f FROM tw_identity.workflow_forms WHERE (org_id,group_id,version,step_id,id,purpose)=(u.org_id,u.group_id,u.version,u.step_id,u.form_id,u.kind);
 c:=tw_identity.workflow_unit_condition_context(u);
 IF c IS NULL THEN
  projected:=f.definition;
  SELECT coalesce(jsonb_agg(e.value->'id' ORDER BY e.pos),'[]'::jsonb) INTO visible
  FROM jsonb_array_elements(f.definition->'fields') WITH ORDINALITY e(value,pos);
  hidden:='[]'::jsonb;
 ELSE
  p:=tw_identity.workflow_condition_projection(c->'form',c->'conditions',c->'routeIds',p_answers);
  IF p->'answers' IS DISTINCT FROM p_answers THEN RAISE EXCEPTION 'Hidden answers must be cleared' USING errcode='22023';END IF;
  projected:=p->'form';visible:=p->'visibleFieldIds';hidden:=p->'hiddenFieldIds';
 END IF;
 IF p_complete THEN
  PERFORM 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_completion_enabled FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Workflow attachment completion unavailable' USING errcode='42501';END IF;
 END IF;
 FOR field IN SELECT value FROM jsonb_array_elements(projected->'fields') WHERE value->>'type'='attachment' LOOP
  -- Every counted record has an immutable reservation/attempt/observation/
  -- publication chain, a registered exact generation and settled hold.
  SELECT count(*) INTO n FROM tw_identity.workflow_attachment_publications_v1 pub
  JOIN tw_identity.workflow_attachment_reservations r ON r.id=pub.reservation_id AND r.org_id=pub.org_id
  JOIN tw_identity.workflow_attachment_attempts_v1 a ON a.attempt_id=pub.attempt_id AND a.reservation_id=r.id AND a.org_id=r.org_id
  JOIN tw_identity.workflow_attachment_observations_v1 o ON o.attempt_id=a.attempt_id AND o.org_id=a.org_id AND o.operation_id=pub.operation_id AND o.generation=pub.generation AND o.destination_id=r.destination_id
  JOIN tw_identity.storage_generation_identity_v1 i ON i.destination_id=r.destination_id AND i.provider_identifier=o.generation AND i.workflow_attempt_id=a.attempt_id
  JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=a.attempt_id AND h.org_id=a.org_id AND h.remaining_bytes=0
  JOIN tw_identity.workflow_attachment_reservation_receipts rr ON rr.reservation_id=r.id
  WHERE (r.org_id,r.group_id,r.version,r.visit_id,r.step_id,r.step_instance_id,r.submission_id,r.form_id,r.destination_id)
  =(u.org_id,u.group_id,u.version,u.visit_id,u.step_id,u.step_instance_id,u.id,u.form_id,w.attachment_destination_id)
  AND r.field_id=(field->>'id')::uuid
  AND coalesce(field->'allowedMimeTypes' ? r.expected_mime,false)
  AND (field->>'maxBytes' IS NULL OR r.expected_bytes<=(field->>'maxBytes')::bigint)
  AND pub.submission_revision<=u.revision;
  IF (field->>'maxFiles' IS NOT NULL AND n>(field->>'maxFiles')::bigint)
  OR (p_complete AND n<(field->>'minFiles')::bigint)
  THEN RAISE EXCEPTION 'Workflow attachment count unavailable' USING errcode='22023';END IF;
  IF n>0 THEN meaningful:=true;END IF;
 END LOOP;
 PERFORM tw_identity.workflow_validate_bound_scalar_answers_v1(projected,p_answers,p_complete,meaningful);
 RETURN jsonb_build_object('visibleFieldIds',visible,'hiddenFieldIds',hidden);
END $bound$;
create or replace function tw_identity.workflow_unit_visibility(u tw_identity.workflow_submission_units,p_answers jsonb,p_complete boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c jsonb;p jsonb;w tw_identity.workflow_versions%rowtype;
begin
 select * into strict w from tw_identity.workflow_versions where (org_id,group_id,version)=(u.org_id,u.group_id,u.version) and sealed_at is not null;
 if w.attachment_destination_id is not null then return tw_identity.workflow_bound_unit_validation_v1(u,p_answers,p_complete);end if;
 c:=tw_identity.workflow_unit_condition_context(u);
 if c is null then return null;end if;
 p:=tw_identity.workflow_validate_conditional_answers(c->'form',c->'conditions',c->'routeIds',p_answers,p_complete);
 return jsonb_build_object('visibleFieldIds',p->'visibleFieldIds','hiddenFieldIds',p->'hiddenFieldIds');
end $$;


REVOKE ALL ON FUNCTION tw_identity.workflow_validate_bound_scalar_answers_v1(jsonb,jsonb,boolean,boolean),
 tw_identity.workflow_bound_unit_validation_v1(tw_identity.workflow_submission_units,jsonb,boolean)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
-- Existing save_submission calls visibility before updating. Existing
-- guard_child calls it again with NEW and requires the matching submitted
-- visibility snapshot, protecting direct writes and acceptance. Existing
-- bound admission and visit guards stay intact.
COMMIT;
