-- D3 owner-private publication candidate; no API grants or intake activation.
begin;
alter table tw_identity.data_intake_gate add column workflow_publication_enabled boolean not null default false;
alter table tw_identity.workflow_versions add column sealed_at timestamptz,
 add column publication_key uuid, add column publication_revision integer check(publication_revision>0),
 add column publication_definition jsonb,
 add constraint workflow_publication_shape check(
 (sealed_at is null and publication_key is null and publication_revision is null and publication_definition is null) or
 (publication_key is not null and publication_revision is not null and publication_definition is not null and jsonb_typeof(publication_definition)='object' and octet_length(publication_definition::text)<=262144)),
 add unique(org_id,group_id,publication_key);
-- Existing synthetic/unsealed rows remain unusable. Only the atomic command
-- creates a fully validated sealed publication. Source routes may be pending.
create table tw_identity.workflow_route_acceptances(
 org_id uuid not null,group_id uuid not null,version integer not null,step_id uuid not null,route_id uuid not null,
 target_group_id uuid not null,target_version integer not null,target_step_id uuid not null,
 accepted_by uuid not null references tw_identity.principals(id),accepted_at timestamptz not null default clock_timestamp(),
 primary key(org_id,group_id,version,step_id,route_id),
 foreign key(org_id,group_id,version,step_id,route_id) references tw_identity.workflow_routes(org_id,group_id,version,step_id,id),
 foreign key(org_id,target_group_id,target_version,target_step_id) references tw_identity.workflow_steps(org_id,group_id,version,id)
);
alter table tw_identity.workflow_route_acceptances enable row level security;
revoke all on tw_identity.workflow_route_acceptances from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_route_acceptance_immutable before update or delete on tw_identity.workflow_route_acceptances for each row execute function tw_identity.workflow_immutable_record();

-- The expected field list is a set; callers may declare it in semantic
-- rather than alphabetical order. Reject null/duplicate expected keys,
-- missing or extra input fields, and non-object inputs.
create function tw_identity.workflow_exact_keys(p jsonb,k text[]) returns boolean
language sql immutable set search_path='' as $$
 select case when jsonb_typeof(p)='object' and k is not null and coalesce(array_ndims(k),1)=1 then
  coalesce((select array_agg(x order by x) from jsonb_object_keys(p) x),'{}'::text[])
  =coalesce((select array_agg(x order by x) from unnest(k) x),'{}'::text[])
 else false end
$$;
-- Candidate-application assertion, not a live test or gate change.
do $exact_keys_check$
begin
 if tw_identity.workflow_exact_keys('{"after":null,"limit":10,"organizationId":"scope"}'::jsonb,ARRAY['organizationId','after','limit']) is distinct from true
 or tw_identity.workflow_exact_keys('{"attemptId":"a","operationId":"b","operatorId":"c","confirm":true}'::jsonb,ARRAY['attemptId','operationId','operatorId','confirm']) is distinct from true
 or tw_identity.workflow_exact_keys('{}'::jsonb,'{}'::text[]) is distinct from true
 or tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a','b']) is distinct from false
 or tw_identity.workflow_exact_keys('{"a":1,"extra":2}'::jsonb,ARRAY['a']) is distinct from false
 or tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a','a']) is distinct from false
 or tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a',NULL::text]) is distinct from false
 or tw_identity.workflow_exact_keys('{}'::jsonb,NULL::text[]) is distinct from false
 or tw_identity.workflow_exact_keys('[]'::jsonb,'{}'::text[]) is distinct from false
 or tw_identity.workflow_exact_keys(NULL::jsonb,'{}'::text[]) is distinct from false
 then raise exception 'Workflow exact-key contract self-check failed';end if;
end $exact_keys_check$;
create function tw_identity.workflow_uuid(p jsonb) returns boolean language sql immutable set search_path='' as $$
 select coalesce(jsonb_typeof(p)='string' and (p#>>'{}') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',false)
$$;
create function tw_identity.workflow_text(p jsonb,n integer,required boolean) returns boolean language sql immutable set search_path='' as $$
 select coalesce(jsonb_typeof(p)='string' and length(p#>>'{}')<=n and (not required or (p#>>'{}') ~ '[^[:space:]]'),false)
$$;
create function tw_identity.workflow_integer(p jsonb,lo numeric,hi numeric) returns boolean language sql immutable set search_path='' as $$
 select case when jsonb_typeof(p)='number' then (p#>>'{}')::numeric between lo and hi and trunc((p#>>'{}')::numeric)=(p#>>'{}')::numeric else false end
$$;
create function tw_identity.workflow_validate_form(p jsonb) returns void
language plpgsql set search_path='' as $$
declare f jsonb;o jsonb;m jsonb;k text;seen uuid[]:='{}';opts uuid[];mimes text[];n numeric;
begin
 if not tw_identity.workflow_exact_keys(p,array['fields','instructions','title']) or octet_length(p::text)>65536
 or not tw_identity.workflow_text(p->'title',80,true) or not tw_identity.workflow_text(p->'instructions',2000,false)
 or jsonb_typeof(p->'fields') is distinct from 'array' then raise exception 'Invalid workflow form' using errcode='22023';end if;
 if jsonb_array_length(p->'fields')=0 then raise exception 'Empty workflow form' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(p->'fields') loop
  if not tw_identity.workflow_uuid(f->'id') or not tw_identity.workflow_text(f->'label',80,true) or not tw_identity.workflow_text(f->'description',2000,false)
   or jsonb_typeof(f->'required') is distinct from 'boolean' then raise exception 'Invalid field' using errcode='22023';end if;
  if (f->>'id')::uuid=any(seen) then raise exception 'Duplicate field' using errcode='22023';end if;
  seen:=array_append(seen,(f->>'id')::uuid);k:=f->>'type';
  if k='attachment' then
   if not tw_identity.workflow_exact_keys(f,array['allowedMimeTypes','description','id','label','maxBytes','maxFiles','minFiles','required','type'])
    or not tw_identity.workflow_integer(f->'minFiles',0,2147483647)
    or not (f->'maxFiles'='null'::jsonb or tw_identity.workflow_integer(f->'maxFiles',1,2147483647))
    or not (f->'maxBytes'='null'::jsonb or tw_identity.workflow_integer(f->'maxBytes',1,9007199254740991))
    or jsonb_typeof(f->'allowedMimeTypes') is distinct from 'array' then raise exception 'Invalid attachment policy' using errcode='22023';end if;
   n:=(f->>'minFiles')::numeric;
   if (f->>'required')::boolean is distinct from (n>0) or (f->>'maxFiles')::numeric<n or jsonb_array_length(f->'allowedMimeTypes')=0 then raise exception 'Invalid attachment limits' using errcode='22023';end if;
   mimes:='{}';
   for m in select value from jsonb_array_elements(f->'allowedMimeTypes') loop
    if jsonb_typeof(m) is distinct from 'string' or (m#>>'{}') not in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain') or (m#>>'{}')=any(mimes)
    then raise exception 'Invalid attachment format' using errcode='22023';end if;
    mimes:=array_append(mimes,m#>>'{}');
   end loop;
  elsif k in ('select','checkboxes') then
   if not tw_identity.workflow_exact_keys(f,array['description','id','label','options','required','type']) or jsonb_typeof(f->'options') is distinct from 'array' then raise exception 'Invalid options' using errcode='22023';end if;
   if jsonb_array_length(f->'options')=0 then raise exception 'Empty options' using errcode='22023';end if;
   opts:='{}';
   for o in select value from jsonb_array_elements(f->'options') loop
    if not tw_identity.workflow_exact_keys(o,array['id','label']) or not tw_identity.workflow_uuid(o->'id') or not tw_identity.workflow_text(o->'label',80,true) then raise exception 'Invalid option' using errcode='22023';end if;
    if (o->>'id')::uuid=any(opts) then raise exception 'Duplicate option' using errcode='22023';end if;opts:=array_append(opts,(o->>'id')::uuid);
   end loop;
  elsif k in ('short_text','long_text','number','date') then
   if not tw_identity.workflow_exact_keys(f,array['description','id','label','required','type']) then raise exception 'Invalid field shape' using errcode='22023';end if;
  else raise exception 'Unsupported field' using errcode='22023';end if;
 end loop;
end $$;

-- Sealing is the only allowed version update. App-facing roles cannot create
-- rows, change a definition, append children after sealing, or bypass triggers.
drop trigger workflow_version_immutable on tw_identity.workflow_versions;
create function tw_identity.workflow_guard_version() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op='DELETE' then raise exception 'Version immutable' using errcode='42501';end if;
 if old.sealed_at is not null or new.sealed_at is null or new.publication_key is null or new.publication_revision is null or new.publication_definition is null
 or (to_jsonb(new)-'sealed_at') is distinct from (to_jsonb(old)-'sealed_at') then raise exception 'Version immutable' using errcode='42501';end if;
 return new;
end $$;
create trigger workflow_version_immutable before update or delete on tw_identity.workflow_versions for each row execute function tw_identity.workflow_guard_version();
create function tw_identity.workflow_guard_definition_insert() returns trigger
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_versions%rowtype;
begin
 select * into strict v from tw_identity.workflow_versions where org_id=new.org_id and group_id=new.group_id and version=new.version for update;
 if v.sealed_at is not null then raise exception 'Version sealed' using errcode='42501';end if;
 if tg_table_name='workflow_forms' then perform tw_identity.workflow_validate_form(new.definition);end if;
 return new;
end $$;
create trigger workflow_step_insert_guard before insert on tw_identity.workflow_steps for each row execute function tw_identity.workflow_guard_definition_insert();
create trigger workflow_form_insert_guard before insert on tw_identity.workflow_forms for each row execute function tw_identity.workflow_guard_definition_insert();
create trigger workflow_route_insert_guard before insert on tw_identity.workflow_routes for each row execute function tw_identity.workflow_guard_definition_insert();
create function tw_identity.workflow_guard_visit_version() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from tw_identity.workflow_versions where org_id=new.org_id and group_id=new.group_id and version=new.version and sealed_at is not null) then raise exception 'Unsealed workflow version' using errcode='42501';end if;
 return new;
end $$;
create trigger workflow_visit_version_guard before insert on tw_identity.workflow_visits for each row execute function tw_identity.workflow_guard_visit_version();

create function tw_identity.workflow_publication_receipt(v tw_identity.workflow_versions) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('organizationId',v.org_id,'groupId',v.group_id,'version',v.version,'revision',v.publication_revision,'published',true,'intakeOpened',false)
$$;
create function tw_identity.workflow_publish(p_org uuid,p_group uuid,p_revision integer,p_key uuid,p_definition jsonb,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();g tw_identity.groups%rowtype;v tw_identity.workflow_versions%rowtype;ver integer;
 s jsonb;f jsonb;r jsonb;sid uuid;fid uuid;rid uuid;seen uuid[]:='{}';reachable uuid[];destinations text[];route_key text;
 pos integer:=0;target_pos bigint;tg uuid;tv integer;ts uuid;k text;purpose text;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_publication_enabled for share;
 if not found then raise exception 'Publication unavailable' using errcode='42501';end if;
 if p_confirm is distinct from true or p_key is null or p_revision is null or p_revision<1 then raise exception 'Explicit publication confirmation required' using errcode='22023';end if;
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.owner_id is distinct from a or tw_identity.data_staff_role(p_org,p_group,a) is distinct from 'Owner' then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.workflow_versions where org_id=p_org and group_id=p_group and publication_key=p_key;
 if found then
  if v.sealed_at is null or v.published_by is distinct from a or v.publication_revision-1 is distinct from p_revision or v.publication_definition is distinct from p_definition then raise exception 'Publication key conflict' using errcode='40001';end if;
  return tw_identity.workflow_publication_receipt(v);
 end if;
 if g.status<>'paused' then raise exception 'Pause group before publication' using errcode='42501';end if;
 if g.revision is distinct from p_revision or g.revision>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not tw_identity.workflow_exact_keys(p_definition,array['steps','title']) or octet_length(p_definition::text)>262144 or not tw_identity.workflow_text(p_definition->'title',80,true) or jsonb_typeof(p_definition->'steps') is distinct from 'array' then raise exception 'Invalid workflow definition' using errcode='22023';end if;
 if jsonb_array_length(p_definition->'steps')=0 then raise exception 'No workflow steps' using errcode='22023';end if;
 select coalesce(max(version),0)+1 into ver from tw_identity.workflow_versions where org_id=p_org and group_id=p_group;
 insert into tw_identity.workflow_versions(org_id,group_id,version,title,published_by,publication_key,publication_revision,publication_definition)
 values(p_org,p_group,ver,p_definition->>'title',a,p_key,p_revision+1,p_definition);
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
 update tw_identity.workflow_versions set sealed_at=clock_timestamp() where org_id=p_org and group_id=p_group and version=ver returning * into v;
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'workflow_published',p_group,p_revision+1);
 return tw_identity.workflow_publication_receipt(v);
end $$;

-- Destination owner authorizes exactly one immutable source route/version.
-- Acceptance does not grant source staff any destination data permissions.
create function tw_identity.workflow_accept_route(p_org uuid,p_source uuid,p_version integer,p_step uuid,p_route uuid,p_target uuid,p_revision integer,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();g tw_identity.groups%rowtype;r tw_identity.workflow_routes%rowtype;prior tw_identity.workflow_route_acceptances%rowtype;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_publication_enabled for share;
 if not found then raise exception 'Route acceptance unavailable' using errcode='42501';end if;
 if p_confirm is distinct from true or p_revision is null or p_revision<1 then raise exception 'Confirmation required' using errcode='22023';end if;
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_target for update;
 if not found or g.owner_id is distinct from a or tw_identity.data_staff_role(p_org,p_target,a) is distinct from 'Owner' or g.status='archived' then raise exception 'Access denied' using errcode='42501';end if;
 select * into r from tw_identity.workflow_routes where org_id=p_org and group_id=p_source and version=p_version and step_id=p_step and id=p_route and kind='next_group' and target_group_id=p_target;
 if not found or not exists(select 1 from tw_identity.workflow_versions where org_id=p_org and group_id=p_source and version=p_version and sealed_at is not null) then raise exception 'Route unavailable' using errcode='42501';end if;
 select * into prior from tw_identity.workflow_route_acceptances where org_id=p_org and group_id=p_source and version=p_version and step_id=p_step and route_id=p_route;
 if found then
  if prior.accepted_by is distinct from a then raise exception 'Route requires a new publication after ownership change' using errcode='40001';end if;
 else
  if g.revision is distinct from p_revision or g.revision>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
  insert into tw_identity.workflow_route_acceptances(org_id,group_id,version,step_id,route_id,target_group_id,target_version,target_step_id,accepted_by)
  values(p_org,p_source,p_version,p_step,p_route,r.target_group_id,r.target_version,r.target_step_id,a);
  update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_target;
  insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'workflow_route_accepted',p_target,p_revision+1);
 end if;
 return jsonb_build_object('routeId',p_route,'targetGroupId',p_target,'accepted',true);
end $$;
create function tw_identity.workflow_route_is_accepted(p_org uuid,p_source uuid,p_version integer,p_step uuid,p_route uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.workflow_routes r join tw_identity.workflow_route_acceptances x on (x.org_id,x.group_id,x.version,x.step_id,x.route_id)=(r.org_id,r.group_id,r.version,r.step_id,r.id)
 join tw_identity.groups g on g.org_id=r.org_id and g.id=r.target_group_id
 where r.org_id=p_org and r.group_id=p_source and r.version=p_version and r.step_id=p_step and r.id=p_route and r.kind='next_group'
 and (x.target_group_id,x.target_version,x.target_step_id)=(r.target_group_id,r.target_version,r.target_step_id)
 and g.owner_id=x.accepted_by and g.status<>'archived' and tw_identity.member_of(g.org_id,x.accepted_by)
 and exists(select 1 from tw_identity.group_grants gg where gg.org_id=g.org_id and gg.group_id=g.id and gg.principal_id=x.accepted_by and gg.preset='Owner'))
$$;
revoke all on function tw_identity.workflow_exact_keys(jsonb,text[]),tw_identity.workflow_uuid(jsonb),tw_identity.workflow_text(jsonb,integer,boolean),tw_identity.workflow_integer(jsonb,numeric,numeric),tw_identity.workflow_validate_form(jsonb),tw_identity.workflow_guard_version(),tw_identity.workflow_guard_definition_insert(),tw_identity.workflow_guard_visit_version(),tw_identity.workflow_publication_receipt(tw_identity.workflow_versions),tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean),tw_identity.workflow_accept_route(uuid,uuid,integer,uuid,uuid,uuid,integer,boolean),tw_identity.workflow_route_is_accepted(uuid,uuid,integer,uuid,uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
