-- Private D3.5 advanced publication candidate. Advanced versions can be
-- sealed for review, but cannot be admitted or visited until enforcement is
-- integrated. No grants, activation or change to existing sealed versions.
begin;
alter table tw_identity.data_intake_gate add column workflow_advanced_publication_enabled boolean not null default false;
alter table tw_identity.data_intake_gate add column workflow_verified_files_enabled boolean not null default false;
alter table tw_identity.workflow_versions add column advanced_conditions jsonb,
 add column attachment_destination_id uuid,
 add constraint workflow_advanced_conditions_shape check(advanced_conditions is null or
  (publication_definition is not null and jsonb_typeof(advanced_conditions)='object' and octet_length(advanced_conditions::text)<=262144));

create function tw_identity.workflow_require_advanced_publication() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_advanced_publication_enabled for share;
 if not found then raise exception 'Advanced publication unavailable' using errcode='42501';end if;
end $$;

-- Explicit one config per step and per primary/additional template; exact
-- published order and route coverage. No legacy choice condition on the
-- same advanced version. Guide text/directions remain independently usable.
create function tw_identity.workflow_validate_advanced_publication(p_org uuid,p_group uuid,p_version integer,p_config jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;s jsonb;c jsonb;f jsonb;t jsonb;routes jsonb;legacy jsonb;i integer:=0;j integer;
begin
 select * into strict w from tw_identity.workflow_versions where org_id=p_org and group_id=p_group and version=p_version;
 if not tw_identity.workflow_exact_keys(p_config,array['steps']) or octet_length(p_config::text)>262144
 or jsonb_typeof(p_config->'steps') is distinct from 'array' then raise exception 'Invalid advanced workflow configuration' using errcode='22023';end if;
 if jsonb_array_length(p_config->'steps')<>jsonb_array_length(w.publication_definition->'steps') then raise exception 'Incomplete advanced step configuration' using errcode='22023';end if;
 if w.guidance_definition is not null and exists(select 1 from jsonb_array_elements(w.guidance_definition->'steps') e where e.value->'condition' is distinct from 'null'::jsonb)
 then raise exception 'Conflicting legacy condition' using errcode='22023';end if;
 for s in select e.value from jsonb_array_elements(w.publication_definition->'steps') with ordinality e(value,pos) order by e.pos loop
  c:=p_config->'steps'->i;i:=i+1;
  if not tw_identity.workflow_exact_keys(c,array['additional','primary','stepId']) or c->'stepId' is distinct from s->'id'
   or jsonb_typeof(c->'additional') is distinct from 'array' then raise exception 'Invalid advanced step scope' using errcode='22023';end if;
  if jsonb_array_length(c->'additional')<>jsonb_array_length(s->'additional') then raise exception 'Incomplete additional form conditions' using errcode='22023';end if;
  t:=c->'primary';f:=s->'primary';
  if not tw_identity.workflow_exact_keys(t,array['conditions','templateId']) or t->'templateId' is distinct from f->'id' then raise exception 'Invalid primary condition scope' using errcode='22023';end if;
  select coalesce(jsonb_agg(e.value->'id' order by e.pos),'[]'::jsonb) into routes from jsonb_array_elements(s->'routes') with ordinality e(value,pos);
  perform tw_identity.workflow_validate_conditions(f->'definition',t->'conditions',routes);
  j:=0;
  for f in select e.value from jsonb_array_elements(s->'additional') with ordinality e(value,pos) order by e.pos loop
   t:=c->'additional'->j;j:=j+1;
   if not tw_identity.workflow_exact_keys(t,array['conditions','templateId']) or t->'templateId' is distinct from f->'id' then raise exception 'Invalid additional condition scope' using errcode='22023';end if;
   -- Additional forms may control their own field visibility, not routes.
   perform tw_identity.workflow_validate_conditions(f->'definition',t->'conditions','[]'::jsonb);
  end loop;
 end loop;
end $$;

create function tw_identity.workflow_publish(p_org uuid,p_group uuid,p_revision integer,p_key uuid,p_definition jsonb,p_confirm boolean,p_guidance jsonb,p_conditions jsonb,p_destination uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();g tw_identity.groups%rowtype;v tw_identity.workflow_versions%rowtype;ver integer;
 s jsonb;f jsonb;r jsonb;sid uuid;fid uuid;rid uuid;seen uuid[]:='{}';reachable uuid[];destinations text[];route_key text;
 pos integer:=0;target_pos bigint;tg uuid;tv integer;ts uuid;k text;purpose text;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_publication_enabled for share;
 if not found then raise exception 'Publication unavailable' using errcode='42501';end if;
 if p_confirm is distinct from true or p_key is null or p_revision is null or p_revision<1 then raise exception 'Explicit publication confirmation required' using errcode='22023';end if;
 if p_guidance is not null then perform tw_identity.workflow_require_guidance();end if;
 if p_conditions is not null then perform tw_identity.workflow_require_advanced_publication();end if;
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
  perform 1 from tw_identity.data_intake_gate where singleton and workflow_verified_files_enabled for share;
  if not found or p_conditions is null then raise exception 'File publication unavailable' using errcode='42501';end if;
  perform 1 from tw_identity.attachment_destinations d where d.org_id=p_org and d.group_id=p_group
   and d.id=p_destination and tw_identity.runtime_destination_registered(d.id) for update;
  if not found then raise exception 'File destination unavailable' using errcode='42501';end if;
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
  select 1 from tw_identity.workflow_forms t cross join lateral jsonb_array_elements(t.definition->'fields') x
  where t.org_id=p_org and t.group_id=p_group and t.version=ver and x.value->>'type'='attachment')
 then raise exception 'File destination without a file field' using errcode='22023';end if;
 if p_guidance is not null then perform tw_identity.workflow_validate_guidance(p_org,p_group,ver,p_guidance);end if;
 if p_conditions is not null then perform tw_identity.workflow_validate_advanced_publication(p_org,p_group,ver,p_conditions);end if;
 update tw_identity.workflow_versions set sealed_at=clock_timestamp() where org_id=p_org and group_id=p_group and version=ver returning * into v;
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'workflow_published',p_group,p_revision+1);
 return tw_identity.workflow_publication_receipt(v);
end $$;

-- Preserve unbound publication contracts and replay checks.
create function tw_identity.workflow_publish(p_org uuid,p_group uuid,p_revision integer,p_key uuid,p_definition jsonb,p_confirm boolean,p_guidance jsonb,p_conditions jsonb) returns jsonb
language sql security definer set search_path='' as $$
 select tw_identity.workflow_publish(p_org,p_group,p_revision,p_key,p_definition,p_confirm,p_guidance,p_conditions,null::uuid)
$$;

-- The six-argument wrapper already delegates to this seven-argument wrapper.
-- Neither may replay an advanced publication while dropping its conditions.
create or replace function tw_identity.workflow_publish(p_org uuid,p_group uuid,p_revision integer,p_key uuid,p_definition jsonb,p_confirm boolean,p_guidance jsonb) returns jsonb
language sql security definer set search_path='' as $$
 select tw_identity.workflow_publish(p_org,p_group,p_revision,p_key,p_definition,p_confirm,p_guidance,null::jsonb)
$$;

-- Admission remains an independent barrier, even if publication is enabled.
-- Existing legacy admissions are unaffected. No enabled flag can bypass it.
create function tw_identity.workflow_guard_advanced_admission() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from tw_identity.workflow_versions w where w.org_id=new.org_id and w.group_id=new.group_id and w.version=new.version and w.advanced_conditions is not null)
 then raise exception 'Advanced workflow admission unavailable' using errcode='42501';end if;
 return new;
end $$;
create trigger workflow_advanced_admission_guard before insert or update on tw_identity.workflow_admissions for each row execute function tw_identity.workflow_guard_advanced_admission();

create or replace function tw_identity.workflow_guard_visit_version() returns trigger language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;
begin
 select * into w from tw_identity.workflow_versions where org_id=new.org_id and group_id=new.group_id and version=new.version and sealed_at is not null;
 if not found then raise exception 'Unsealed workflow version' using errcode='42501';end if;
 if w.advanced_conditions is not null then raise exception 'Advanced workflow admission unavailable' using errcode='42501';end if;
 if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 return new;
end $$;

revoke all on function tw_identity.workflow_require_advanced_publication(),tw_identity.workflow_validate_advanced_publication(uuid,uuid,integer,jsonb),
 tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb,jsonb,uuid),
 tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb,jsonb),tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb),
 tw_identity.workflow_guard_advanced_admission(),tw_identity.workflow_guard_visit_version()
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
