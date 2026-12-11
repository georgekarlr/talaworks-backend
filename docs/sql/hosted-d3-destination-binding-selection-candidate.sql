-- Inactive source candidate: bound workflow publication and signed destination discovery.
-- No public endpoint, grants, key provisioning, provider access or activation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_versions,
 tw_identity.workflow_attachment_reservations,tw_identity.workflow_attachment_attempts_v1
 IN SHARE ROW EXCLUSIVE MODE;
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_transfer_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR to_regprocedure('tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb,jsonb)') IS NULL
 OR to_regprocedure('tw_attachment_http_private.dispatch_workflow_storage_v1(text,text,text)') IS NULL
 THEN RAISE EXCEPTION 'Inactive workflow destination prerequisites required';END IF;
END $preflight$;
ALTER TABLE tw_identity.data_intake_gate
 ADD COLUMN workflow_attachment_binding_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_attachment_binding_review_only_v1 CHECK(NOT workflow_attachment_binding_enabled);
-- Use the established advanced publication materialization logic. The new
-- binding is present at INSERT, before sealing; no UPDATE to sealed versions.
create function tw_identity.workflow_publish(p_org uuid,p_group uuid,p_revision integer,p_key uuid,p_definition jsonb,p_confirm boolean,p_guidance jsonb,p_conditions jsonb,p_destination uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();g tw_identity.groups%rowtype;v tw_identity.workflow_versions%rowtype;ver integer;
 s jsonb;f jsonb;r jsonb;sid uuid;fid uuid;rid uuid;seen uuid[]:='{}';reachable uuid[];destinations text[];route_key text;
 pos integer:=0;target_pos bigint;tg uuid;tv integer;ts uuid;k text;purpose text;
 d tw_identity.attachment_destinations%rowtype;fp text;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_publication_enabled for share;
 if not found then raise exception 'Publication unavailable' using errcode='42501';end if;
 if p_confirm is distinct from true or p_key is null or p_revision is null or p_revision<1 then raise exception 'Explicit publication confirmation required' using errcode='22023';end if;
 if p_guidance is not null then perform tw_identity.workflow_require_guidance();end if;
 if p_conditions is not null then perform tw_identity.workflow_require_advanced_publication();end if;
 if p_destination is not null then
  perform 1 from tw_identity.data_intake_gate where singleton and workflow_attachment_binding_enabled for share;
  if not found then raise exception 'Workflow destination binding unavailable' using errcode='42501';end if;
 end if;
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.owner_id is distinct from a or tw_identity.data_staff_role(p_org,p_group,a) is distinct from 'Owner' then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.workflow_versions where org_id=p_org and group_id=p_group and publication_key=p_key;
 if found then
  if v.sealed_at is null or v.published_by is distinct from a or v.publication_revision-1 is distinct from p_revision or v.publication_definition is distinct from p_definition or v.guidance_definition is distinct from p_guidance or v.advanced_conditions is distinct from p_conditions or v.attachment_destination_id is distinct from p_destination then raise exception 'Publication key conflict' using errcode='40001';end if;
  return tw_identity.workflow_publication_receipt(v);
 end if;
 if g.status<>'paused' then raise exception 'Pause group before publication' using errcode='42501';end if;
 if g.revision is distinct from p_revision or g.revision>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not tw_identity.workflow_exact_keys(p_definition,array['steps','title']) or octet_length(p_definition::text)>262144 or not tw_identity.workflow_text(p_definition->'title',80,true) or jsonb_typeof(p_definition->'steps') is distinct from 'array' then raise exception 'Invalid workflow definition' using errcode='22023';end if;
 if jsonb_array_length(p_definition->'steps')=0 then raise exception 'No workflow steps' using errcode='22023';end if;
 if p_destination is not null then
  select * into strict d from tw_identity.attachment_destinations where (org_id,group_id,id)=(p_org,p_group,p_destination) and enabled and verified_at is not null for update;
  if d.mode='talaworks_managed' then select fingerprint into fp from tw_identity.managed_destination_bindings where destination_id=d.id;
  elsif d.mode='byos' then select fingerprint into fp from tw_identity.byos_destination_bindings where destination_id=d.id;
  else raise exception 'Workflow destination unavailable' using errcode='42501';end if;
  if fp is null or not coalesce(tw_identity.runtime_destination_registered(d.id),false)
   or not coalesce(tw_identity.physical_binding_matches(d.id,d.mode,fp),false)
  then raise exception 'Workflow destination unavailable' using errcode='42501';end if;
 end if;
 select coalesce(max(version),0)+1 into ver from tw_identity.workflow_versions where org_id=p_org and group_id=p_group;
 insert into tw_identity.workflow_versions(org_id,group_id,version,title,published_by,publication_key,publication_revision,publication_definition,guidance_definition,advanced_conditions,attachment_destination_id)
 values(p_org,p_group,ver,p_definition->>'title',a,p_key,p_revision+1,p_definition,p_guidance,p_conditions,p_destination);
 -- First materialize all local steps/forms; later resolve only forward edges.
 for s in select value from jsonb_array_elements(p_definition->'steps') loop
  pos:=pos+1;
  if not tw_identity.workflow_exact_keys(s,array['additional','allowAdditional','id','primary','routes','title']) or not tw_identity.workflow_uuid(s->'id')
   or not tw_identity.workflow_text(s->'title',80,true) or jsonb_typeof(s->'allowAdditional') is distinct from 'boolean'
   or jsonb_typeof(s->'additional') is distinct from 'array' or jsonb_typeof(s->'routes') is distinct from 'array' then raise exception 'Invalid step' using errcode='22023';end if;
  if jsonb_array_length(s->'routes')=0 or (not (s->>'allowAdditional')::boolean and jsonb_array_length(s->'additional')>0) then raise exception 'Invalid step policy' using errcode='22023';end if;
  sid:=(s->>'id')::uuid;
  if sid=any(seen) then raise exception 'Duplicate configuration ID' using errcode='22023';end if;seen:=array_append(seen,sid);
  insert into tw_identity.workflow_steps(org_id,group_id,version,id,position,title,allow_additional) values(p_org,p_group,ver,sid,pos,s->>'title',(s->>'allowAdditional')::boolean);
  for f,purpose in select s->'primary','primary'::text union all select value,'additional'::text from jsonb_array_elements(s->'additional') loop
   if not tw_identity.workflow_exact_keys(f,array['definition','id']) or not tw_identity.workflow_uuid(f->'id') then raise exception 'Invalid form template' using errcode='22023';end if;
   fid:=(f->>'id')::uuid;if fid=any(seen) then raise exception 'Duplicate configuration ID' using errcode='22023';end if;seen:=array_append(seen,fid);
   insert into tw_identity.workflow_forms(org_id,group_id,version,step_id,id,purpose,definition) values(p_org,p_group,ver,sid,fid,purpose,f->'definition');
  end loop;
 end loop;
 reachable:=array[(p_definition->'steps'->0->>'id')::uuid];pos:=0;
 for s in select value from jsonb_array_elements(p_definition->'steps') loop
  pos:=pos+1;sid:=(s->>'id')::uuid;destinations:='{}';
  if not sid=any(reachable) then raise exception 'Unreachable step' using errcode='22023';end if;
  for r in select value from jsonb_array_elements(s->'routes') loop
   if not tw_identity.workflow_uuid(r->'id') then raise exception 'Invalid route ID' using errcode='22023';end if;
   rid:=(r->>'id')::uuid;if rid=any(seen) then raise exception 'Duplicate configuration ID' using errcode='22023';end if;seen:=array_append(seen,rid);
   k:=r->>'kind';tg:=null;tv:=null;ts:=null;
   if k in ('approve','reject') then
    if not tw_identity.workflow_exact_keys(r,array['id','kind']) then raise exception 'Invalid terminal route' using errcode='22023';end if;
    route_key:=k;
   elsif k='next_step' then
    if not tw_identity.workflow_exact_keys(r,array['id','kind','targetStepId']) or not tw_identity.workflow_uuid(r->'targetStepId') then raise exception 'Invalid step route' using errcode='22023';end if;
    tg:=p_group;tv:=ver;ts:=(r->>'targetStepId')::uuid;
    select position into target_pos from tw_identity.workflow_steps where org_id=p_org and group_id=p_group and version=ver and id=ts;
    if not found or target_pos<=pos then raise exception 'Backward or unknown step route' using errcode='22023';end if;
    reachable:=array_append(reachable,ts);route_key:=k||':'||ts::text;
   elsif k='next_group' then
    if not tw_identity.workflow_exact_keys(r,array['id','kind','targetGroupId','targetStepId','targetVersion']) or not tw_identity.workflow_uuid(r->'targetGroupId') or not tw_identity.workflow_uuid(r->'targetStepId') or not tw_identity.workflow_integer(r->'targetVersion',1,2147483647) then raise exception 'Invalid group route' using errcode='22023';end if;
    tg:=(r->>'targetGroupId')::uuid;tv:=(r->>'targetVersion')::integer;ts:=(r->>'targetStepId')::uuid;
    -- Only an already-sealed first step of a different group. This also
    -- prevents version-graph cycles; no cross-organization lookup.
    if tg=p_group or not exists(select 1 from tw_identity.workflow_steps x join tw_identity.workflow_versions y using(org_id,group_id,version) join tw_identity.groups z on z.org_id=x.org_id and z.id=x.group_id
     where x.org_id=p_org and x.group_id=tg and x.version=tv and x.id=ts and x.position=1 and y.sealed_at is not null and z.status<>'archived') then raise exception 'Destination unavailable' using errcode='42501';end if;
    route_key:=k||':'||tg::text||':'||tv::text||':'||ts::text;
   else raise exception 'Invalid route kind' using errcode='22023';end if;
   if route_key=any(destinations) then raise exception 'Duplicate route destination' using errcode='22023';end if;destinations:=array_append(destinations,route_key);
   insert into tw_identity.workflow_routes(org_id,group_id,version,step_id,id,kind,target_group_id,target_version,target_step_id) values(p_org,p_group,ver,sid,rid,k,tg,tv,ts);
  end loop;
 end loop;
 if p_destination is not null and not exists(
  select 1 from tw_identity.workflow_forms x cross join lateral jsonb_array_elements(x.definition->'fields') e
  where (x.org_id,x.group_id,x.version)=(p_org,p_group,ver) and e.value->>'type'='attachment')
 then raise exception 'No attachment fields for destination binding' using errcode='22023';end if;
 if p_guidance is not null then perform tw_identity.workflow_validate_guidance(p_org,p_group,ver,p_guidance);end if;
 if p_conditions is not null then perform tw_identity.workflow_validate_advanced_publication(p_org,p_group,ver,p_conditions);end if;
 update tw_identity.workflow_versions set sealed_at=clock_timestamp() where org_id=p_org and group_id=p_group and version=ver returning * into v;
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'workflow_published',p_group,p_revision+1);
 return tw_identity.workflow_publication_receipt(v);
end $$;


-- Keep legacy signature and receipt shape. Legacy callers cannot replay a
-- bound publication while dropping its destination.
CREATE OR REPLACE FUNCTION tw_identity.workflow_publish(p_org uuid,p_group uuid,p_revision integer,p_key uuid,p_definition jsonb,p_confirm boolean,p_guidance jsonb,p_conditions jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $delegate$
 SELECT tw_identity.workflow_publish(p_org,p_group,p_revision,p_key,p_definition,p_confirm,p_guidance,p_conditions,NULL::uuid)
$delegate$;
REVOKE ALL ON FUNCTION tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb,jsonb,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;

-- Read-only exact reservation discovery, never a general group destination
-- list. Request contains no destination, mode, fingerprint or provider ID.
CREATE FUNCTION tw_identity.workflow_private_resolve_destination_v1(p_request jsonb)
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
REVOKE ALL ON FUNCTION tw_identity.workflow_private_resolve_destination_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
-- Extend only the separate D3 proof domain. D2 and recovery unchanged.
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
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['workflow.claim','workflow.spend','workflow.observe','workflow.storedTarget','workflow.publish','workflow.receipt','workflow.resolveDestination'])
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
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_transfers_enabled)
 THEN RAISE EXCEPTION 'Workflow storage unavailable' USING errcode='42501';END IF;
 prior_context:=current_setting('tw.user_storage_context',true);
 e:=tw_attachment_http_private.begin_workflow_storage_call_v1(p_operation,p_envelope,p_signature);
 v:=e->'payload';
 expected:=CASE p_operation
  WHEN 'workflow.resolveDestination' THEN 'p_request'
  WHEN 'workflow.claim' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.spend' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_request'
  WHEN 'workflow.observe' THEN 'p_attempt,p_destination,p_fingerprint,p_generation,p_intent,p_mode,p_operation,p_request,p_result'
  WHEN 'workflow.storedTarget' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.publish' THEN 'p_attempt,p_bytes,p_destination,p_fingerprint,p_generation,p_mime,p_mode,p_request,p_sha256'
  WHEN 'workflow.receipt' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  ELSE NULL END;
 IF expected IS NULL OR (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(v) k) IS DISTINCT FROM expected
 OR EXISTS(SELECT 1 FROM jsonb_each(v) j WHERE CASE WHEN j.key='p_request' THEN jsonb_typeof(j.value)<>'object' WHEN j.key='p_bytes' THEN jsonb_typeof(j.value)<>'number' ELSE jsonb_typeof(j.value)<>'string' END)
 THEN RAISE EXCEPTION 'Invalid workflow proof payload' USING errcode='42501';END IF;
 CASE p_operation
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
