-- C3 intake production-review candidate. Apply after the C3 directory migration.
-- Portable Supabase SQL; apply once after baseline review and authorization.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create table tw_identity.group_intake_settings (
 org_id uuid not null, group_id uuid primary key,
 instructions text not null default '' check(length(instructions)<=2000),
 metadata_fields jsonb not null default '[]'::jsonb check(jsonb_typeof(metadata_fields)='array' and jsonb_array_length(metadata_fields)<=12),
 eligibility_mode text not null default 'allowlist' check(eligibility_mode in ('allowlist','open_authenticated')),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create table tw_identity.group_applicants (
 org_id uuid not null, group_id uuid not null, principal_id uuid not null references tw_identity.principals(id),
 added_by uuid not null references tw_identity.principals(id), added_at timestamptz not null default now(),
 primary key(group_id,principal_id), foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create index group_applicants_principal on tw_identity.group_applicants(principal_id);
create index group_applicants_added_by on tw_identity.group_applicants(added_by);
alter table tw_identity.group_intake_settings enable row level security;
alter table tw_identity.group_applicants enable row level security;
revoke all on tw_identity.group_intake_settings,tw_identity.group_applicants from public,anon,authenticated;

create function tw_identity.group_intake_detail(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g jsonb; s tw_identity.group_intake_settings%rowtype;
begin
 g:=tw_identity.group_directory_summary(p_org,p_group,a);
 if g->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501'; end if;
 select * into s from tw_identity.group_intake_settings where org_id=p_org and group_id=p_group;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,
 'canEdit',g->>'status'<>'archived','mode','metadata_only','intakeAvailable',false,
 'instructions',coalesce(s.instructions,''),'metadataFields',coalesce(s.metadata_fields,'[]'::jsonb),
 'eligibilityMode',coalesce(s.eligibility_mode,'allowlist'),'applicantPrincipalIds',
 coalesce((select jsonb_agg(principal_id order by principal_id) from tw_identity.group_applicants where org_id=p_org and group_id=p_group),'[]'::jsonb));
end $$;

create function tw_identity.group_intake_command(p_org uuid,p_group uuid,p_revision integer,p_command text,p_payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g tw_identity.groups%rowtype; summary jsonb; f jsonb; item jsonb; candidate uuid; seen uuid[]:='{}'; m text;
begin
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.status='archived' then raise exception 'Access denied' using errcode='42501'; end if;
 summary:=tw_identity.group_directory_summary(p_org,p_group,a);
 if summary->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501'; end if;
 if p_revision is null or p_revision<>g.revision then raise exception 'Revision conflict' using errcode='40001'; end if;
 if p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>16000 then raise exception 'Invalid settings' using errcode='22023'; end if;
 insert into tw_identity.group_intake_settings(org_id,group_id) values(p_org,p_group) on conflict(group_id) do nothing;
 if p_command='update_intake' then
  if (select array_agg(k order by k) from jsonb_object_keys(p_payload) k) is distinct from array['instructions','metadataFields'] or
   jsonb_typeof(p_payload->'instructions') is distinct from 'string' or length(p_payload->>'instructions')>2000 or
   jsonb_typeof(p_payload->'metadataFields') is distinct from 'array' then raise exception 'Invalid settings' using errcode='22023'; end if;
  if jsonb_array_length(p_payload->'metadataFields')>12 then raise exception 'Too many fields' using errcode='22023'; end if;
  for f in select value from jsonb_array_elements(p_payload->'metadataFields') loop
   if jsonb_typeof(f)<>'object' then raise exception 'Invalid field' using errcode='22023'; end if;
   if (select array_agg(k order by k) from jsonb_object_keys(f) k) is distinct from array['id','label','required','type'] or
    jsonb_typeof(f->'id') is distinct from 'string' or (f->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
    jsonb_typeof(f->'label') is distinct from 'string' or length(btrim(f->>'label')) not between 1 and 80 or length(f->>'label')>80 or
    jsonb_typeof(f->'type') is distinct from 'string' or f->>'type' not in ('short_text','long_text','number','date') or
    jsonb_typeof(f->'required') is distinct from 'boolean' then raise exception 'Invalid field' using errcode='22023'; end if;
   candidate:=(f->>'id')::uuid;
   if candidate=any(seen) then raise exception 'Duplicate field' using errcode='22023'; end if;
   seen:=array_append(seen,candidate);
  end loop;
  update tw_identity.group_intake_settings set instructions=btrim(p_payload->>'instructions'),metadata_fields=p_payload->'metadataFields' where org_id=p_org and group_id=p_group;
 elsif p_command='update_eligibility' then
  if (select array_agg(k order by k) from jsonb_object_keys(p_payload) k) is distinct from array['applicantPrincipalIds','confirmScopeChange','mode'] or
   p_payload->'confirmScopeChange' is distinct from 'true'::jsonb or
   jsonb_typeof(p_payload->'mode') is distinct from 'string' or p_payload->>'mode' not in ('allowlist','open_authenticated') or
   jsonb_typeof(p_payload->'applicantPrincipalIds') is distinct from 'array' then raise exception 'Invalid eligibility' using errcode='22023'; end if;
  m:=p_payload->>'mode';
  if jsonb_array_length(p_payload->'applicantPrincipalIds')>100 or (m='open_authenticated' and jsonb_array_length(p_payload->'applicantPrincipalIds')<>0) then raise exception 'Invalid eligibility' using errcode='22023'; end if;
  for item in select value from jsonb_array_elements(p_payload->'applicantPrincipalIds') loop
   if jsonb_typeof(item)<>'string' or (item#>>'{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'Invalid applicant' using errcode='22023'; end if;
   candidate:=(item#>>'{}')::uuid;
   if candidate=any(seen) then raise exception 'Invalid applicant' using errcode='22023'; end if;
   -- Only existing verified native principals; no email search or organization membership requirement.
   if not exists(select 1 from tw_identity.principals p join auth.users u on u.id=p.id
    join tw_identity.identities i on i.principal_id=p.id
    where p.id=candidate and p.state='active' and u.email_confirmed_at is not null and u.email is not null
    and not u.is_anonymous and (u.banned_until is null or u.banned_until<now())
    and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=p.id::text and i.status='active') then
    raise exception 'Applicant unavailable' using errcode='22023';
   end if;
   seen:=array_append(seen,candidate);
  end loop;
  delete from tw_identity.group_applicants where org_id=p_org and group_id=p_group and not(principal_id=any(seen));
  insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) select p_org,p_group,x,a from unnest(seen) x on conflict(group_id,principal_id) do nothing;
  update tw_identity.group_intake_settings set eligibility_mode=m where org_id=p_org and group_id=p_group;
 else raise exception 'Invalid command' using errcode='22023'; end if;
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'group_'||p_command,p_group,g.revision+1);
 return tw_identity.group_intake_detail(p_org,p_group);
end $$;

-- Private predicate for future D1. Never grants staff access or authorizes a submission by itself.
create function tw_identity.native_applicant_eligible(p_org uuid,p_group uuid) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 return exists(select 1 from tw_identity.groups g join tw_identity.organizations o on o.id=g.org_id
 join tw_identity.group_intake_settings s on s.org_id=g.org_id and s.group_id=g.id
 join tw_identity.principals p on p.id=a
 join tw_identity.identities i on i.principal_id=a
 where g.org_id=p_org and g.id=p_group and g.status='active' and o.status='active' and p.state='active'
 and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=a::text and i.status='active'
 and (s.eligibility_mode='open_authenticated' or exists(select 1 from tw_identity.group_applicants x where x.org_id=p_org and x.group_id=p_group and x.principal_id=a)));
end $$;
revoke all on function tw_identity.group_intake_detail(uuid,uuid),tw_identity.group_intake_command(uuid,uuid,integer,text,jsonb),tw_identity.native_applicant_eligible(uuid,uuid) from public,anon,authenticated;
grant execute on function tw_identity.group_intake_detail(uuid,uuid),tw_identity.group_intake_command(uuid,uuid,integer,text,jsonb) to authenticated;
create function public.tw_c3_group_intake_detail(p_org uuid,p_group uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.group_intake_detail(p_org,p_group)$$;
create function public.tw_c3_group_intake_command(p_org uuid,p_group uuid,p_revision integer,p_command text,p_payload jsonb) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.group_intake_command(p_org,p_group,p_revision,p_command,p_payload)$$;
revoke all on function public.tw_c3_group_intake_detail(uuid,uuid),public.tw_c3_group_intake_command(uuid,uuid,integer,text,jsonb) from public,anon,authenticated;
grant execute on function public.tw_c3_group_intake_detail(uuid,uuid),public.tw_c3_group_intake_command(uuid,uuid,integer,text,jsonb) to authenticated;

-- Supabase may grant service_role privileges by default. Scope revocations
-- to the new intake objects; retain existing C2/C3 directory grants.
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.group_intake_settings,tw_identity.group_applicants from service_role';
  execute 'revoke all on function tw_identity.group_intake_detail(uuid,uuid),tw_identity.group_intake_command(uuid,uuid,integer,text,jsonb),tw_identity.native_applicant_eligible(uuid,uuid) from service_role';
  execute 'revoke all on function public.tw_c3_group_intake_detail(uuid,uuid),public.tw_c3_group_intake_command(uuid,uuid,integer,text,jsonb) from service_role';
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where ((n.nspname='public' and p.proname like 'tw_c3_group_intake_%') or
     (n.nspname='tw_identity' and p.proname in ('group_intake_detail','group_intake_command','native_applicant_eligible')))
    and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='tw_identity' and c.relname in ('group_intake_settings','group_applicants')
    and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'C3 intake service role boundary failed';end if;
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname like 'tw_c3_group_intake_%')<>2
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname like 'tw_c3_group_intake_%'
   and (p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or not has_function_privilege('authenticated',p.oid,'EXECUTE')))
 or (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='tw_identity' and p.proname in ('group_intake_detail','group_intake_command','native_applicant_eligible'))<>3
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='tw_identity' and p.proname in ('group_intake_detail','group_intake_command','native_applicant_eligible')
   and (not p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE')
    or has_function_privilege('authenticated',p.oid,'EXECUTE') is distinct from (p.proname<>'native_applicant_eligible')))
 then raise exception 'C3 intake RPC boundary failed';end if;
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('group_intake_settings','group_applicants'))<>2
 or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='tw_identity' and c.relkind='r'
   and (not c.relrowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
    or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')))
 then raise exception 'C3 intake private table boundary failed';end if;
end $$;
commit;
