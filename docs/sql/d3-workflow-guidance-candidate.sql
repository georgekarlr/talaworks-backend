-- Private D3 guidance candidate. Guide file binding and actual outcome
-- document release are intentionally unavailable. No operational grants.
begin;
alter table tw_identity.data_intake_gate add column workflow_guidance_enabled boolean not null default false;
alter table tw_identity.workflow_versions add column guidance_definition jsonb,
 add constraint workflow_guidance_shape check(guidance_definition is null or (jsonb_typeof(guidance_definition)='object' and octet_length(guidance_definition::text)<=262144));
-- Existing version guard permits only sealed_at to change, including this new
-- column in the immutable comparison. No post-seal sidecar attachment.
create function tw_identity.workflow_require_guidance() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_guidance_enabled for share;
 if not found then raise exception 'Workflow guidance unavailable' using errcode='42501';end if;
end $$;
create function tw_identity.workflow_validate_guidance(p_org uuid,p_group uuid,p_version integer,p jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_versions%rowtype;s jsonb;g jsonb;r jsonb;gr jsonb;c jsonb;f jsonb;q jsonb;x jsonb;
 i integer:=0;j integer;seen_options text[];used_routes text[];chosen_routes text[];option_id text;route_id text;
begin
 select * into strict v from tw_identity.workflow_versions where org_id=p_org and group_id=p_group and version=p_version;
 if not tw_identity.workflow_exact_keys(p,array['overview','referenceIds','steps']) or octet_length(p::text)>262144
 or not tw_identity.workflow_text(p->'overview',4000,false) or jsonb_typeof(p->'referenceIds') is distinct from 'array'
 or jsonb_typeof(p->'steps') is distinct from 'array' then raise exception 'Invalid guidance' using errcode='22023';end if;
 -- Until version-scoped verified guide objects exist, do not publish opaque
 -- references that cannot be resolved or safely downloaded.
 if jsonb_array_length(p->'referenceIds')<>0 then raise exception 'Guide storage unavailable' using errcode='42501';end if;
 if jsonb_array_length(p->'steps')<>jsonb_array_length(v.publication_definition->'steps') then raise exception 'Incomplete guidance' using errcode='22023';end if;
 for s in select e.value from jsonb_array_elements(v.publication_definition->'steps') with ordinality e(value,n) order by e.n loop
  g:=p->'steps'->i;i:=i+1;
  if not tw_identity.workflow_exact_keys(g,array['condition','instructions','referenceIds','routes','stepId'])
   or g->'stepId' is distinct from s->'id' or not tw_identity.workflow_text(g->'instructions',4000,false)
   or jsonb_typeof(g->'referenceIds') is distinct from 'array' or jsonb_typeof(g->'routes') is distinct from 'array'
  then raise exception 'Invalid step guidance' using errcode='22023';end if;
  if jsonb_array_length(g->'referenceIds')<>0 then raise exception 'Guide storage unavailable' using errcode='42501';end if;
  if jsonb_array_length(g->'routes')<>jsonb_array_length(s->'routes') then raise exception 'Incomplete route guidance' using errcode='22023';end if;
  j:=0;
  for r in select e.value from jsonb_array_elements(s->'routes') with ordinality e(value,n) order by e.n loop
   gr:=g->'routes'->j;j:=j+1;
   if not tw_identity.workflow_exact_keys(gr,array['allowDocuments','directions','routeId'])
    or gr->'routeId' is distinct from r->'id' or not tw_identity.workflow_text(gr->'directions',2000,false)
    or jsonb_typeof(gr->'allowDocuments') is distinct from 'boolean'
   then raise exception 'Invalid route guidance' using errcode='22023';end if;
  end loop;
  c:=g->'condition';
  if c='null'::jsonb then continue;end if;
  if not tw_identity.workflow_exact_keys(c,array['choices','fieldId']) or not tw_identity.workflow_uuid(c->'fieldId')
   or jsonb_typeof(c->'choices') is distinct from 'array' then raise exception 'Invalid condition' using errcode='22023';end if;
  select e.value into f from jsonb_array_elements(s->'primary'->'definition'->'fields') e where e.value->'id'=c->'fieldId';
  if not found or f->>'type' is distinct from 'select' or f->'required' is distinct from 'true'::jsonb then raise exception 'Condition requires a required primary single-choice field' using errcode='22023';end if;
  if jsonb_array_length(c->'choices')<>jsonb_array_length(f->'options') then raise exception 'Incomplete choice coverage' using errcode='22023';end if;
  seen_options:='{}';used_routes:='{}';
  for q in select value from jsonb_array_elements(c->'choices') loop
   if not tw_identity.workflow_exact_keys(q,array['optionId','routeIds']) or not tw_identity.workflow_uuid(q->'optionId') or jsonb_typeof(q->'routeIds') is distinct from 'array' then raise exception 'Invalid choice route' using errcode='22023';end if;
   option_id:=q->>'optionId';
   if option_id=any(seen_options) or not exists(select 1 from jsonb_array_elements(f->'options') e where e.value->>'id'=option_id) or jsonb_array_length(q->'routeIds')=0 then raise exception 'Unknown or duplicate choice' using errcode='22023';end if;
   seen_options:=array_append(seen_options,option_id);chosen_routes:='{}';
   for x in select value from jsonb_array_elements(q->'routeIds') loop
    if not tw_identity.workflow_uuid(x) then raise exception 'Invalid route ID' using errcode='22023';end if;
    route_id:=x#>>'{}';
    if route_id=any(chosen_routes) or not exists(select 1 from jsonb_array_elements(s->'routes') e where e.value->>'id'=route_id) then raise exception 'Unknown or duplicate choice route' using errcode='22023';end if;
    chosen_routes:=array_append(chosen_routes,route_id);
    if not route_id=any(used_routes) then used_routes:=array_append(used_routes,route_id);end if;
   end loop;
  end loop;
  if cardinality(used_routes)<>jsonb_array_length(s->'routes') then raise exception 'Unmapped route' using errcode='22023';end if;
 end loop;
end $$;

-- New overload validates and seals guidance in the SAME publication transaction.
create function tw_identity.workflow_publish(p_org uuid,p_group uuid,p_revision integer,p_key uuid,p_definition jsonb,p_confirm boolean,p_guidance jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();g tw_identity.groups%rowtype;v tw_identity.workflow_versions%rowtype;ver integer;
 s jsonb;f jsonb;r jsonb;sid uuid;fid uuid;rid uuid;seen uuid[]:='{}';reachable uuid[];destinations text[];route_key text;
 pos integer:=0;target_pos bigint;tg uuid;tv integer;ts uuid;k text;purpose text;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_publication_enabled for share;
 if not found then raise exception 'Publication unavailable' using errcode='42501';end if;
 if p_confirm is distinct from true or p_key is null or p_revision is null or p_revision<1 then raise exception 'Explicit publication confirmation required' using errcode='22023';end if;
 if p_guidance is not null then perform tw_identity.workflow_require_guidance();end if;
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.owner_id is distinct from a or tw_identity.data_staff_role(p_org,p_group,a) is distinct from 'Owner' then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.workflow_versions where org_id=p_org and group_id=p_group and publication_key=p_key;
 if found then
  if v.sealed_at is null or v.published_by is distinct from a or v.publication_revision-1 is distinct from p_revision or v.publication_definition is distinct from p_definition or v.guidance_definition is distinct from p_guidance then raise exception 'Publication key conflict' using errcode='40001';end if;
  return tw_identity.workflow_publication_receipt(v);
 end if;
 if g.status<>'paused' then raise exception 'Pause group before publication' using errcode='42501';end if;
 if g.revision is distinct from p_revision or g.revision>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not tw_identity.workflow_exact_keys(p_definition,array['steps','title']) or octet_length(p_definition::text)>262144 or not tw_identity.workflow_text(p_definition->'title',80,true) or jsonb_typeof(p_definition->'steps') is distinct from 'array' then raise exception 'Invalid workflow definition' using errcode='22023';end if;
 if jsonb_array_length(p_definition->'steps')=0 then raise exception 'No workflow steps' using errcode='22023';end if;
 select coalesce(max(version),0)+1 into ver from tw_identity.workflow_versions where org_id=p_org and group_id=p_group;
 insert into tw_identity.workflow_versions(org_id,group_id,version,title,published_by,publication_key,publication_revision,publication_definition,guidance_definition)
 values(p_org,p_group,ver,p_definition->>'title',a,p_key,p_revision+1,p_definition,p_guidance);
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
 if p_guidance is not null then perform tw_identity.workflow_validate_guidance(p_org,p_group,ver,p_guidance);end if;
 update tw_identity.workflow_versions set sealed_at=clock_timestamp() where org_id=p_org and group_id=p_group and version=ver returning * into v;
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'workflow_published',p_group,p_revision+1);
 return tw_identity.workflow_publication_receipt(v);
end $$;

-- Keep the prior signature for existing callers. Its explicit NULL is a
-- nonconditional version, not a way to amend or bypass a guided publication.
create or replace function tw_identity.workflow_publish(p_org uuid,p_group uuid,p_revision integer,p_key uuid,p_definition jsonb,p_confirm boolean) returns jsonb
language sql security definer set search_path='' as $$
 select tw_identity.workflow_publish(p_org,p_group,p_revision,p_key,p_definition,p_confirm,null::jsonb)
$$;
-- Authoritative condition uses accepted, exact primary snapshot. Legacy
-- versions have no guidance. Disabling guidance freezes guided transitions,
-- rather than falling back to all configured routes.
create function tw_identity.workflow_route_matches(v tw_identity.workflow_visits,s tw_identity.workflow_step_instances,p_route uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;g jsonb;c jsonb;q jsonb;u tw_identity.workflow_submission_units%rowtype;
begin
 if s.visit_id is distinct from v.id or s.org_id is distinct from v.org_id or s.group_id is distinct from v.group_id or s.version is distinct from v.version then return false;end if;
 if not exists(select 1 from tw_identity.workflow_routes where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=p_route) then return false;end if;
 select * into w from tw_identity.workflow_versions where org_id=v.org_id and group_id=v.group_id and version=v.version and sealed_at is not null;
 if not found then return false;end if;
 if w.guidance_definition is null then return true;end if;
 perform tw_identity.workflow_require_guidance();
 select e.value into g from jsonb_array_elements(w.guidance_definition->'steps') e where e.value->>'stepId'=s.step_id::text;
 if not found then return false;end if;
 c:=g->'condition';
 if c='null'::jsonb then return true;end if;
 if jsonb_typeof(c) is distinct from 'object' then return false;end if;
 select * into u from tw_identity.workflow_submission_units where org_id=v.org_id and group_id=v.group_id and version=v.version and visit_id=v.id and step_id=s.step_id and step_instance_id=s.id and kind='primary' and state='accepted' for update;
 if not found then return false;end if;
 select e.value into q from jsonb_array_elements(c->'choices') e where e.value->'optionId'=u.answers->(c->>'fieldId');
 if not found then return false;end if;
 return coalesce((q->'routeIds') ? p_route::text,false);
end $$;
-- Shared operational filter for both route preview and execution. Call only
-- under organization/visit locks; execution also locks the destination group.
create function tw_identity.workflow_route_operational(v tw_identity.workflow_visits,s tw_identity.workflow_step_instances,r tw_identity.workflow_routes,p_applicant uuid,p_role text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if (r.org_id,r.group_id,r.version,r.step_id) is distinct from (v.org_id,v.group_id,v.version,s.step_id)
 or p_role is null or p_role not in ('Owner','Manager','Processor','Approver')
 or (r.kind<>'next_step' and p_role not in ('Owner','Manager','Approver')) then return false;end if;
 if tw_identity.workflow_route_matches(v,s,r.id) is distinct from true then return false;end if;
 if r.kind='next_group' then
  return v.visit_number<2147483647
   and tw_identity.workflow_route_is_accepted(v.org_id,v.group_id,v.version,s.step_id,r.id)
   and tw_identity.workflow_destination_eligible(v.org_id,r.target_group_id,p_applicant)
   and exists(select 1 from tw_identity.workflow_admissions x join tw_identity.workflow_versions y using(org_id,group_id,version) where x.org_id=v.org_id and x.group_id=r.target_group_id and x.version=r.target_version and y.sealed_at is not null
    and (y.guidance_definition is null or exists(select 1 from tw_identity.data_intake_gate where singleton and workflow_guidance_enabled)))
   and not exists(select 1 from tw_identity.intake_rule_versions where org_id=v.org_id and group_id=r.target_group_id)
   and not exists(select 1 from tw_identity.workflow_visits q join tw_identity.workflow_applications z on z.id=q.application_id where q.org_id=v.org_id and q.group_id=r.target_group_id and z.applicant_id=p_applicant);
 elsif r.kind='next_step' then
  return s.sequence<2147483647 and exists(select 1 from tw_identity.workflow_steps x join tw_identity.workflow_steps y using(org_id,group_id,version) where x.org_id=v.org_id and x.group_id=v.group_id and x.version=v.version and x.id=r.target_step_id and y.id=s.step_id and x.position>y.position);
 end if;
 return r.kind in ('approve','reject');
end $$;
-- Prevent starting/transferring into a guided version while guidance is off.
create or replace function tw_identity.workflow_guard_visit_version() returns trigger language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;
begin
 select * into w from tw_identity.workflow_versions where org_id=new.org_id and group_id=new.group_id and version=new.version and sealed_at is not null;
 if not found then raise exception 'Unsealed workflow version' using errcode='42501';end if;
 if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 return new;
end $$;
create or replace function tw_identity.workflow_transition(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_route uuid,p_visit_revision integer,p_step_revision integer,p_key uuid,p_close_optional boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();j tw_identity.workflow_applications%rowtype;v tw_identity.workflow_visits%rowtype;
 s tw_identity.workflow_step_instances%rowtype;r tw_identity.workflow_routes%rowtype;prior tw_identity.workflow_transition_receipts%rowtype;
 n tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;ns tw_identity.workflow_step_instances%rowtype;
 role_name text;optional_count bigint;next_state text;result jsonb;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_transitions_enabled for share;
 if not found then raise exception 'Transitions unavailable' using errcode='42501';end if;
 if p_key is null or p_route is null or p_visit_revision is null or p_step_revision is null or p_visit_revision<1 or p_step_revision<1 or p_close_optional is null then raise exception 'Invalid transition command' using errcode='22023';end if;
 -- The shared organization lock serializes all group operations. Resolve the
 -- immutable route from the exact source scope before locking destination.
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 role_name:=tw_identity.data_staff_role(p_org,p_group,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 select rr.* into r from tw_identity.workflow_routes rr join tw_identity.workflow_visits vv
 on (rr.org_id,rr.group_id,rr.version)=(vv.org_id,vv.group_id,vv.version)
 join tw_identity.workflow_step_instances ss on ss.visit_id=vv.id and ss.step_id=rr.step_id
 where vv.org_id=p_org and vv.group_id=p_group and vv.application_id=p_application and vv.id=p_visit and ss.id=p_step and rr.id=p_route
 and exists(select 1 from tw_identity.workflow_versions w where w.org_id=vv.org_id and w.group_id=vv.group_id and w.version=vv.version and w.sealed_at is not null);
 if not found then raise exception 'Route unavailable' using errcode='42501';end if;
 if r.kind<>'next_step' and role_name not in ('Owner','Manager','Approver') then raise exception 'Decision authority required' using errcode='42501';end if;
 if r.kind='next_group' then
  perform 1 from tw_identity.groups where org_id=p_org and id=r.target_group_id for update;
  if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 end if;
 select * into j from tw_identity.workflow_applications where org_id=p_org and id=p_application for update;
 if not found or j.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.workflow_visits where org_id=p_org and group_id=p_group and application_id=j.id and id=p_visit for update;
 if not found then raise exception 'Visit unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_visit_mutable(v.id);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.step_id is distinct from r.step_id or s.version is distinct from r.version then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into prior from tw_identity.workflow_transition_receipts where visit_id=v.id and request_key=p_key;
 if found then
  if prior.actor_id is distinct from a or prior.step_instance_id is distinct from s.id or prior.route_id is distinct from r.id
   or prior.original_visit_revision is distinct from p_visit_revision or prior.original_step_revision is distinct from p_step_revision or prior.close_optional is distinct from p_close_optional
  then raise exception 'Transition key conflict' using errcode='40001';end if;
  return prior.receipt;
 end if;
 if v.state<>'active' or s.state<>'in_review' then raise exception 'Transition unavailable' using errcode='42501';end if;
 if v.revision is distinct from p_visit_revision or s.revision is distinct from p_step_revision or greatest(v.revision,s.revision)>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not tw_identity.workflow_step_ready(v.id,s.id) then raise exception 'Required submissions not accepted' using errcode='42501';end if;
 if tw_identity.workflow_route_operational(v,s,r,j.applicant_id,role_name) is distinct from true then raise exception 'Route unavailable for current application' using errcode='42501';end if;
 select count(*) into optional_count from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 if optional_count>0 and not p_close_optional then raise exception 'Explicit optional closure required' using errcode='22023';end if;
 if exists(select 1 from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft') and revision>=2147483647) then raise exception 'Revision exhausted' using errcode='40001';end if;
 -- Record dispositions even for already submitted optional content, retaining
 -- original answers and timestamps. Unsubmitted units become cancelled.
 insert into tw_identity.workflow_optional_closures(visit_id,submission_id,closed_by)
 select v.id,id,a from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 update tw_identity.workflow_submission_units set state='cancelled',revision=revision+1 where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft');
 next_state:=case r.kind when 'reject' then 'rejected' else 'completed' end;
 update tw_identity.workflow_step_instances set state=next_state,revision=revision+1 where id=s.id returning * into s;
 update tw_identity.workflow_visits set revision=revision+1,state=case r.kind when 'approve' then 'approved' when 'reject' then 'rejected' when 'next_group' then 'transferred' else 'active' end where id=v.id returning * into v;
 if r.kind='next_step' then
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'step_changed','completed');
  u:=tw_identity.workflow_open_step(v,r.target_step_id,s.sequence+1);
  select * into strict ns from tw_identity.workflow_step_instances where id=u.step_instance_id;
 elsif r.kind='next_group' then
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'group_changed','transferred');
  insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(v.org_id,v.application_id,r.target_group_id,r.target_version,v.visit_number+1) returning * into n;
  u:=tw_identity.workflow_open_step(n,r.target_step_id,1);
 else
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'status_changed',v.state);
 end if;
 result:=jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'visitRevision',v.revision,'stepInstanceId',s.id,'stepRevision',s.revision,
 'routeId',r.id,'outcome',r.kind,'visitState',v.state,'stepState',s.state,'optionalClosed',optional_count,
 'next',case when r.kind='next_step' then tw_identity.workflow_unit_receipt(v,ns,u) else null end);
 insert into tw_identity.workflow_transition_receipts(org_id,visit_id,step_instance_id,request_key,actor_id,route_id,original_visit_revision,original_step_revision,close_optional,receipt)
 values(p_org,v.id,s.id,p_key,a,r.id,p_visit_revision,p_step_revision,p_close_optional,result);
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'workflow_transition_'||r.kind,v.id);
 return result;
end $$;
-- Eligible pre-submission guide: only exact active admitted version. Return
-- creator-authored material/requirements, never applicant records, answers,
-- provider identifiers, or an unaccepted destination group's guide.
create function tw_identity.workflow_group_guide(p_org uuid,p_group uuid,p_version integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;steps jsonb;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform tw_identity.workflow_require_guidance();
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Guide unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found or not coalesce(tw_identity.native_applicant_eligible(p_org,p_group),false) then raise exception 'Guide unavailable' using errcode='42501';end if;
 select y.* into w from tw_identity.workflow_admissions x join tw_identity.workflow_versions y using(org_id,group_id,version)
 where x.org_id=p_org and x.group_id=p_group and x.version=p_version and y.sealed_at is not null;
 if not found or exists(select 1 from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group) then raise exception 'Guide unavailable' using errcode='42501';end if;
 select coalesce(jsonb_agg(jsonb_build_object('stepId',s.value->'id','title',s.value->'title',
 'instructions',coalesce(g.value->'instructions','""'::jsonb),'formInstructions',s.value->'primary'->'definition'->'instructions',
 'referenceIds','[]'::jsonb,'primaryRequirements',coalesce((select jsonb_agg(f.value order by f.n) from jsonb_array_elements(s.value->'primary'->'definition'->'fields') with ordinality f(value,n) where f.value->>'type'='attachment'),'[]'::jsonb),
 'additionalTemplates',coalesce((select jsonb_agg(jsonb_build_object('templateId',a.value->'id','title',a.value->'definition'->'title','when','if_requested','instructions',a.value->'definition'->'instructions','requirements',coalesce((select jsonb_agg(f.value order by f.n) from jsonb_array_elements(a.value->'definition'->'fields') with ordinality f(value,n) where f.value->>'type'='attachment'),'[]'::jsonb)) order by a.n) from jsonb_array_elements(s.value->'additional') with ordinality a(value,n)),'[]'::jsonb),
 'condition',coalesce(g.value->'condition','null'::jsonb),
 'conditionOptions',coalesce((select f.value->'options' from jsonb_array_elements(s.value->'primary'->'definition'->'fields') f where f.value->'id'=g.value->'condition'->'fieldId'),'[]'::jsonb),
 'routes',coalesce((select jsonb_agg(r.value||jsonb_build_object('directions',coalesce(rg.value->'directions','""'::jsonb),'allowDocuments',coalesce(rg.value->'allowDocuments','false'::jsonb)) order by r.n) from jsonb_array_elements(s.value->'routes') with ordinality r(value,n)
 left join lateral (select z.value from jsonb_array_elements(coalesce(g.value->'routes','[]'::jsonb)) z where z.value->'routeId'=r.value->'id') rg on true),'[]'::jsonb)) order by s.n),'[]'::jsonb)
 into steps from jsonb_array_elements(w.publication_definition->'steps') with ordinality s(value,n)
 left join lateral(select z.value from jsonb_array_elements(coalesce(w.guidance_definition->'steps','[]'::jsonb)) z where z.value->'stepId'=s.value->'id') g on true;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'version',p_version,'title',w.title,'overview',coalesce(w.guidance_definition->'overview','""'::jsonb),'referenceIds','[]'::jsonb,'steps',steps);
end $$;
-- Staff preview is condition-filtered and permission-filtered, with the same
-- readiness and destination constraints as transition. This is advisory;
-- the transaction rechecks every condition and revision at execution.
create function tw_identity.workflow_available_routes(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;j tw_identity.workflow_applications%rowtype;r tw_identity.workflow_routes%rowtype;
 a uuid:=tw_identity.actor();role_name text;items jsonb:='[]';optional_count bigint;ready boolean;w tw_identity.workflow_versions%rowtype;rg jsonb;
begin
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'staff');
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_transitions_enabled for share;
 if not found then raise exception 'Transitions unavailable' using errcode='42501';end if;
 select * into strict j from tw_identity.workflow_applications where id=v.application_id and org_id=v.org_id;
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.state<>'in_review' then raise exception 'Step unavailable' using errcode='42501';end if;
 role_name:=tw_identity.data_staff_role(p_org,p_group,a);
 select * into strict w from tw_identity.workflow_versions where org_id=v.org_id and group_id=v.group_id and version=v.version and sealed_at is not null;
 if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 select count(*) into optional_count from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 ready:=tw_identity.workflow_step_ready(v.id,s.id) and greatest(v.revision,s.revision)<2147483647;
 if ready and not exists(select 1 from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft') and revision>=2147483647) then
  for r in select * from tw_identity.workflow_routes where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id order by id loop
   if tw_identity.workflow_route_operational(v,s,r,j.applicant_id,role_name) is distinct from true then continue;end if;
   select z.value into rg from jsonb_array_elements(coalesce(w.guidance_definition->'steps','[]'::jsonb)) g cross join lateral jsonb_array_elements(g.value->'routes') z where g.value->>'stepId'=s.step_id::text and z.value->>'routeId'=r.id::text;
   items:=items||jsonb_build_array(jsonb_build_object('routeId',r.id,'kind',r.kind,'targetGroupId',r.target_group_id,'targetVersion',r.target_version,'targetStepId',r.target_step_id,
    'defaultDirections',coalesce(rg->'directions','""'::jsonb),'allowDocuments',coalesce(rg->'allowDocuments','false'::jsonb)));

  end loop;
 end if;
 return jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'stepInstanceId',s.id,'visitRevision',v.revision,'stepRevision',s.revision,'ready',ready,'optionalOpen',optional_count,'outcomeDocumentsAvailable',false,'routes',items);
end $$;
revoke all on function tw_identity.workflow_require_guidance(),tw_identity.workflow_validate_guidance(uuid,uuid,integer,jsonb),tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb),tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean),tw_identity.workflow_route_matches(tw_identity.workflow_visits,tw_identity.workflow_step_instances,uuid),tw_identity.workflow_route_operational(tw_identity.workflow_visits,tw_identity.workflow_step_instances,tw_identity.workflow_routes,uuid,text),tw_identity.workflow_guard_visit_version(),tw_identity.workflow_group_guide(uuid,uuid,integer),tw_identity.workflow_available_routes(uuid,uuid,uuid,uuid,uuid),tw_identity.workflow_transition(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,uuid,boolean) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
