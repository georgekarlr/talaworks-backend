-- D2 attachment planning production-review candidate, after D1 processing.
-- Apply once after baseline review; all admission gates remain disabled.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
do $$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled)
 then raise exception 'D1 gates must remain disabled';end if;
end $$;
alter table tw_identity.data_intake_gate add column attachment_planning_enabled boolean not null default false;
-- Operator-managed registry, not provider credentials or arbitrary browser URLs.
create table tw_identity.attachment_destinations(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,group_id uuid not null,
 mode text not null check(mode in ('talaworks_managed','byos')),
 label text not null check(length(btrim(label)) between 1 and 80),
 quota_bytes bigint not null check(quota_bytes between 1 and 9007199254740991),
 enabled boolean not null default false,verified_at timestamptz,
 unique(org_id,group_id,id),foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create table tw_identity.group_attachment_plans(
 org_id uuid not null,group_id uuid primary key,
 mode text not null check(mode in ('none','talaworks_managed','byos')),
 destination_id uuid,slots jsonb not null default '[]'::jsonb check(jsonb_typeof(slots)='array' and jsonb_array_length(slots)<=5),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id),
 foreign key(org_id,group_id,destination_id) references tw_identity.attachment_destinations(org_id,group_id,id),
 check((mode='none' and destination_id is null and slots='[]'::jsonb) or (mode<>'none' and jsonb_array_length(slots)>0))
);
create index attachment_plans_destination on tw_identity.group_attachment_plans(destination_id);
alter table tw_identity.attachment_destinations enable row level security;
alter table tw_identity.group_attachment_plans enable row level security;
revoke all on tw_identity.attachment_destinations,tw_identity.group_attachment_plans from public,anon,authenticated;

create function tw_identity.require_attachment_planning() returns void language plpgsql stable security definer set search_path='' as $$
begin
 perform tw_identity.require_data_processing();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_planning_enabled) then raise exception 'Attachment planning unavailable' using errcode='42501';end if;
end $$;
create function tw_identity.attachment_plan_detail(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g jsonb; p tw_identity.group_attachment_plans%rowtype;
begin
 perform tw_identity.require_attachment_planning();
 g:=tw_identity.group_directory_summary(p_org,p_group,a);
 if g->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501';end if;
 select * into p from tw_identity.group_attachment_plans where org_id=p_org and group_id=p_group;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,
 'canEdit',g->>'myRole'='Owner' and g->>'status'='paused','mode',coalesce(p.mode,'none'),'destinationId',p.destination_id,
 'slots',coalesce(p.slots,'[]'::jsonb),'uploadsAvailable',false,
 'destinations',coalesce((select jsonb_agg(jsonb_build_object('destinationId',d.id,'mode',d.mode,'label',d.label,'ready',d.enabled and d.verified_at is not null) order by d.label,d.id)
 from tw_identity.attachment_destinations d where d.org_id=p_org and d.group_id=p_group),'[]'::jsonb));
end $$;
create function tw_identity.attachment_plan_save(p_org uuid,p_group uuid,p_revision integer,p_payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g tw_identity.groups%rowtype; summary jsonb; m text; dst uuid; f jsonb; seen uuid[]:='{}'; sid uuid; mt jsonb; types text[]; n numeric; lo bigint; hi bigint;
begin
 perform tw_identity.require_attachment_planning();
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.status<>'paused' then raise exception 'Pause intake before changing attachment plan' using errcode='42501';end if;
 summary:=tw_identity.group_directory_summary(p_org,p_group,a);
 if summary->>'myRole'<>'Owner' then raise exception 'Access denied' using errcode='42501';end if;
 if p_revision is null or p_revision<>g.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 if p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>12000 then raise exception 'Invalid plan' using errcode='22023';end if;
 if (select array_agg(k order by k) from jsonb_object_keys(p_payload) k) is distinct from array['confirm','destinationId','mode','slots'] or
 p_payload->'confirm' is distinct from 'true'::jsonb or jsonb_typeof(p_payload->'mode') is distinct from 'string' or jsonb_typeof(p_payload->'slots') is distinct from 'array' then raise exception 'Invalid plan' using errcode='22023';end if;
 m:=p_payload->>'mode';
 if m not in ('none','talaworks_managed','byos') or jsonb_array_length(p_payload->'slots')>5 then raise exception 'Invalid plan' using errcode='22023';end if;
 if p_payload->'destinationId'<>'null'::jsonb then
  if jsonb_typeof(p_payload->'destinationId') is distinct from 'string' or (p_payload->>'destinationId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'Invalid destination' using errcode='22023';end if;
  dst:=(p_payload->>'destinationId')::uuid;
  if not exists(select 1 from tw_identity.attachment_destinations where org_id=p_org and group_id=p_group and id=dst and mode=m and enabled and verified_at is not null) then raise exception 'Destination unavailable' using errcode='42501';end if;
 end if;
 if (m='none' and (dst is not null or jsonb_array_length(p_payload->'slots')<>0)) or (m<>'none' and jsonb_array_length(p_payload->'slots')=0) then raise exception 'Invalid plan' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(p_payload->'slots') loop
  if jsonb_typeof(f)<>'object' then raise exception 'Invalid slot' using errcode='22023';end if;
  if (select array_agg(k order by k) from jsonb_object_keys(f) k) is distinct from array['allowedMimeTypes','label','maxBytes','maxFiles','minFiles','slotId'] or
  jsonb_typeof(f->'slotId') is distinct from 'string' or (f->>'slotId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
  jsonb_typeof(f->'label') is distinct from 'string' or length(btrim(f->>'label')) not between 1 and 80 or length(f->>'label')>80 or
  jsonb_typeof(f->'allowedMimeTypes') is distinct from 'array' or coalesce(jsonb_typeof(f->'maxBytes'),'missing') not in ('number','null') or
  jsonb_typeof(f->'minFiles') is distinct from 'number' or coalesce(jsonb_typeof(f->'maxFiles'),'missing') not in ('number','null') then raise exception 'Invalid slot' using errcode='22023';end if;
  sid:=(f->>'slotId')::uuid;
  if sid=any(seen) then raise exception 'Duplicate slot' using errcode='22023';end if;
  seen:=array_append(seen,sid);n:=(f->>'maxBytes')::numeric;
  if n is not null and (n<>trunc(n) or n not between 1 and 9007199254740991) then raise exception 'Invalid file size' using errcode='22023';end if;
  n:=(f->>'minFiles')::numeric;
  if n<>trunc(n) or n not between 0 and 9007199254740991 then raise exception 'Invalid minimum' using errcode='22023';end if;lo:=n::bigint;
  n:=(f->>'maxFiles')::numeric;
  if n is not null and (n<>trunc(n) or n not between 1 and 9007199254740991) then raise exception 'Invalid maximum' using errcode='22023';end if;hi:=n::bigint;
  if lo>hi or jsonb_array_length(f->'allowedMimeTypes') not between 1 and 9 then raise exception 'Invalid slot limits' using errcode='22023';end if;
  types:='{}';
  for mt in select value from jsonb_array_elements(f->'allowedMimeTypes') loop
   if jsonb_typeof(mt)<>'string' or (mt#>>'{}') not in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain') or (mt#>>'{}')=any(types) then raise exception 'Invalid file type' using errcode='22023';end if;
   types:=array_append(types,mt#>>'{}');
  end loop;
 end loop;
 insert into tw_identity.group_attachment_plans(org_id,group_id,mode,destination_id,slots) values(p_org,p_group,m,dst,p_payload->'slots')
 on conflict(group_id) do update set mode=excluded.mode,destination_id=excluded.destination_id,slots=excluded.slots;
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'attachment_plan_saved',p_group,p_revision+1);
 return tw_identity.attachment_plan_detail(p_org,p_group);
end $$;

-- Prevent D1 opening from bypassing a configured file requirement. No operational
-- attachment rule publication or upload route is introduced by this candidate.
create or replace function tw_identity.data_intake_control(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g jsonb; s tw_identity.group_intake_settings%rowtype; v tw_identity.intake_rule_versions%rowtype; ready boolean;
begin
 perform tw_identity.require_data_processing();
 g:=tw_identity.group_directory_summary(p_org,p_group,a);
 if g->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501';end if;
 select * into s from tw_identity.group_intake_settings where org_id=p_org and group_id=p_group;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 ready:=coalesce(v.version is not null and v.instructions=s.instructions and v.metadata_fields=s.metadata_fields and jsonb_array_length(s.metadata_fields)>0 and
 (s.eligibility_mode='open_authenticated' or exists(select 1 from tw_identity.group_applicants x join tw_identity.principals p on p.id=x.principal_id join auth.users u on u.id=p.id join tw_identity.identities i on i.principal_id=p.id
 where x.org_id=p_org and x.group_id=p_group and p.state='active' and u.email_confirmed_at is not null and not u.is_anonymous and u.email is not null and (u.banned_until is null or u.banned_until<now()) and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=p.id::text and i.status='active')),false);
 ready:=ready and not exists(select 1 from tw_identity.group_attachment_plans where org_id=p_org and group_id=p_group and mode<>'none');
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,'status',g->>'status','publishedVersion',v.version,
 'repeatPolicy',v.repeat_policy,'canOpen',g->>'status'='paused' and ready,'canPause',g->>'status'='active');
end $$;

revoke all on function tw_identity.require_attachment_planning(),tw_identity.attachment_plan_detail(uuid,uuid),tw_identity.attachment_plan_save(uuid,uuid,integer,jsonb) from public,anon,authenticated;
grant execute on function tw_identity.attachment_plan_detail(uuid,uuid),tw_identity.attachment_plan_save(uuid,uuid,integer,jsonb) to authenticated;
create function public.tw_d2_attachment_plan(p_org uuid,p_group uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.attachment_plan_detail(p_org,p_group)$$;
create function public.tw_d2_save_attachment_plan(p_org uuid,p_group uuid,p_revision integer,p_payload jsonb) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.attachment_plan_save(p_org,p_group,p_revision,p_payload)$$;
revoke all on function public.tw_d2_attachment_plan(uuid,uuid),public.tw_d2_save_attachment_plan(uuid,uuid,integer,jsonb) from public,anon,authenticated;
grant execute on function public.tw_d2_attachment_plan(uuid,uuid),public.tw_d2_save_attachment_plan(uuid,uuid,integer,jsonb) to authenticated;

-- Scope revocations to new planning objects and the replaced intake control.
revoke all on function tw_identity.data_intake_control(uuid,uuid) from public,anon,authenticated;
grant execute on function tw_identity.data_intake_control(uuid,uuid) to authenticated;
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.attachment_destinations,tw_identity.group_attachment_plans from service_role';
  execute 'revoke all on function tw_identity.require_attachment_planning(),tw_identity.attachment_plan_detail(uuid,uuid),tw_identity.attachment_plan_save(uuid,uuid,integer,jsonb) from service_role';
  execute 'revoke all on function public.tw_d2_attachment_plan(uuid,uuid),public.tw_d2_save_attachment_plan(uuid,uuid,integer,jsonb) from service_role';
  execute 'revoke all on function tw_identity.data_intake_control(uuid,uuid) from service_role';
 end if;
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where ((n.nspname='public' and p.proname in ('tw_d2_attachment_plan','tw_d2_save_attachment_plan')) or (n.nspname='tw_identity' and p.proname in ('require_attachment_planning','attachment_plan_detail','attachment_plan_save','data_intake_control'))) and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('attachment_destinations','group_attachment_plans') and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D2 planning service role boundary failed';end if;
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('tw_d2_attachment_plan','tw_d2_save_attachment_plan'))<>2
 or (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_attachment_planning','attachment_plan_detail','attachment_plan_save','data_intake_control'))<>4
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('tw_d2_attachment_plan','tw_d2_save_attachment_plan')
  and (p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or not has_function_privilege('authenticated',p.oid,'EXECUTE')))
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_attachment_planning','attachment_plan_detail','attachment_plan_save','data_intake_control')
  and (not p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE')
   or has_function_privilege('authenticated',p.oid,'EXECUTE') is distinct from (p.proname in ('attachment_plan_detail','attachment_plan_save','data_intake_control'))))
 then raise exception 'D2 planning RPC boundary failed';end if;
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('attachment_destinations','group_attachment_plans'))<>2
 or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r'
  and (not c.relrowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
 then raise exception 'D2 planning private table boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled)
 then raise exception 'D2 planning gates must remain disabled';end if;
end $$;
commit;
