-- C3 group directory production-review candidate, not a deployed migration.
-- Apply once, after C2 parity and recovery review, with explicit authorization.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
-- Fail closed on inconsistent pre-existing ownership; do not repair live data
-- implicitly. DDL below also fails if C3 objects are already present.
do $$
begin
 if exists(select 1 from tw_identity.groups g where not exists(
  select 1 from tw_identity.group_grants r where (r.org_id,r.group_id,r.principal_id,r.preset)=(g.org_id,g.id,g.owner_id,'Owner')))
 or exists(select 1 from tw_identity.group_grants r join tw_identity.groups g on (g.org_id,g.id)=(r.org_id,r.group_id)
  where r.preset='Owner' and r.principal_id<>g.owner_id)
 then raise exception 'Existing group ownership inconsistent; review before C3' using errcode='40001';end if;
end $$;
alter table tw_identity.groups add column revision integer not null default 1 check(revision>0);
alter table tw_identity.groups add column creation_key uuid;
alter table tw_identity.groups add column created_by uuid references tw_identity.principals(id);
create unique index groups_creation_key on tw_identity.groups(org_id,created_by,creation_key) where creation_key is not null;
create index groups_created_by on tw_identity.groups(created_by);
-- Structured access audit remains private under the existing audit-table RLS.
alter table tw_identity.audit add column subject_principal_id uuid references tw_identity.principals(id);
alter table tw_identity.audit add column previous_group_role text check(previous_group_role in ('Owner','Manager','Processor','Approver','Viewer'));
alter table tw_identity.audit add column new_group_role text check(new_group_role in ('Owner','Manager','Processor','Approver','Viewer'));
alter table tw_identity.audit add column group_revision integer check(group_revision>0);
create index audit_subject_principal on tw_identity.audit(subject_principal_id);

-- All directory writes lock the organization first (same order as invitation/revocation).
create function tw_identity.group_directory_lock(p_org uuid,p_actor uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found or not tw_identity.member_of(p_org,p_actor) then
  raise exception 'Access denied' using errcode='42501';
 end if;
end $$;

create function tw_identity.group_directory_summary(p_org uuid,p_group uuid,p_actor uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare g tw_identity.groups%rowtype; r text;
begin
 if not tw_identity.member_of(p_org,p_actor) then raise exception 'Access denied' using errcode='42501'; end if;
 select * into g from tw_identity.groups where org_id=p_org and id=p_group;
 if not found then raise exception 'Access denied' using errcode='42501'; end if;
 select preset into r from tw_identity.group_grants where org_id=p_org and group_id=p_group and principal_id=p_actor;
 if r is null or (r='Owner') is distinct from (g.owner_id=p_actor) then raise exception 'Access denied' using errcode='42501'; end if;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'displayName',g.name,'ownerPrincipalId',g.owner_id,'status',g.status,'revision',g.revision,'myRole',r,
 'canManageMembers',g.status<>'archived' and r in ('Owner','Manager'),'canTransferOwnership',g.status<>'archived' and r='Owner',
 'intakeAvailable',false);
end $$;

create function tw_identity.group_directory_list(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); creates boolean;
begin
 if not tw_identity.member_of(p_org,a) then raise exception 'Access denied' using errcode='42501'; end if;
 select m.can_create_groups or o.owner_id=a into creates from tw_identity.memberships m join tw_identity.organizations o on o.id=m.org_id where m.org_id=p_org and m.principal_id=a;
 return jsonb_build_object('canCreateGroups',coalesce(creates,false),'groups',
 coalesce((select jsonb_agg(tw_identity.group_directory_summary(p_org,q.id,a) order by q.id)
 from (select g.id from tw_identity.groups g join tw_identity.group_grants r on r.org_id=g.org_id and r.group_id=g.id and r.principal_id=a
 where g.org_id=p_org order by g.id limit 200) q),'[]'::jsonb));
end $$;

create function tw_identity.group_directory_detail(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); summary jsonb; manager boolean;
begin
 summary:=tw_identity.group_directory_summary(p_org,p_group,a);
 manager:=(summary->>'myRole') in ('Owner','Manager');
 return jsonb_build_object('group',summary,'members',coalesce((
 select jsonb_agg(jsonb_build_object('principalId',r.principal_id,'displayName',u.email,'preset',r.preset) order by r.principal_id)
 from tw_identity.group_grants r join tw_identity.memberships m on m.org_id=r.org_id and m.principal_id=r.principal_id
 join auth.users u on u.id=r.principal_id join tw_identity.principals p on p.id=r.principal_id
 where r.org_id=p_org and r.group_id=p_group and m.status='active' and p.state='active' and u.email_confirmed_at is not null and not u.is_anonymous
 and (u.banned_until is null or u.banned_until<now()) and (manager or r.principal_id=a)),'[]'::jsonb),
 'eligibleMembers',case when (summary->>'canManageMembers')::boolean then coalesce((
 select jsonb_agg(jsonb_build_object('principalId',m.principal_id,'displayName',u.email) order by m.principal_id)
 from tw_identity.memberships m join auth.users u on u.id=m.principal_id join tw_identity.principals p on p.id=m.principal_id
 where m.org_id=p_org and m.status='active' and p.state='active' and u.email_confirmed_at is not null and not u.is_anonymous
 and (u.banned_until is null or u.banned_until<now())),'[]'::jsonb) else '[]'::jsonb end);
end $$;

create function tw_identity.group_directory_create(p_org uuid,p_name text,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g tw_identity.groups%rowtype;
begin
 perform tw_identity.group_directory_lock(p_org,a);
 if not exists(select 1 from tw_identity.memberships m join tw_identity.organizations o on o.id=m.org_id
 where m.org_id=p_org and m.principal_id=a and m.status='active' and (m.can_create_groups or o.owner_id=a)) then raise exception 'Access denied' using errcode='42501'; end if;
 if p_name is null or length(btrim(p_name)) not between 1 and 120 or p_key is null then raise exception 'Invalid request' using errcode='22023'; end if;
 select * into g from tw_identity.groups where org_id=p_org and created_by=a and creation_key=p_key;
 if found then
  if g.name<>btrim(p_name) then raise exception 'Creation key conflict' using errcode='23505'; end if;
  return tw_identity.group_directory_summary(p_org,g.id,a);
 end if;
 -- Directory only: paused by default; no intake or submission route is enabled.
 insert into tw_identity.groups(org_id,name,owner_id,status,created_by,creation_key) values(p_org,btrim(p_name),a,'paused',a,p_key) returning * into g;
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(p_org,g.id,a,'Owner');
 insert into tw_identity.audit(actor_id,org_id,event,target_id,subject_principal_id,new_group_role,group_revision)
 values(a,p_org,'group_created',g.id,a,'Owner',g.revision);
 return tw_identity.group_directory_summary(p_org,g.id,a);
end $$;

create function tw_identity.group_directory_command(p_org uuid,p_group uuid,p_revision integer,p_command text,p_target uuid,p_preset text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g tw_identity.groups%rowtype; r text; prior text;
begin
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.status='archived' then raise exception 'Access denied' using errcode='42501'; end if;
 select preset into r from tw_identity.group_grants where org_id=p_org and group_id=p_group and principal_id=a;
 if r is null or r not in ('Owner','Manager') or (r='Owner') is distinct from (g.owner_id=a) then raise exception 'Access denied' using errcode='42501'; end if;
 if p_revision is null or p_revision<>g.revision then raise exception 'Revision conflict' using errcode='40001'; end if;
 if p_target is null or p_target=a or p_target=g.owner_id then raise exception 'Invalid target' using errcode='22023'; end if;
 if not exists(select 1 from tw_identity.memberships m join tw_identity.principals p on p.id=m.principal_id join auth.users u on u.id=p.id
 where m.org_id=p_org and m.principal_id=p_target and m.status='active' and p.state='active' and u.email_confirmed_at is not null and not u.is_anonymous and (u.banned_until is null or u.banned_until<now()))
 then raise exception 'Member unavailable' using errcode='42501'; end if;
 select preset into prior from tw_identity.group_grants where org_id=p_org and group_id=p_group and principal_id=p_target;
 if prior='Owner' or (r='Manager' and prior='Manager') then raise exception 'Access denied' using errcode='42501'; end if;
 if p_command='assign_role' then
  if p_preset is null or p_preset not in ('Manager','Processor','Approver','Viewer') or (r='Manager' and p_preset='Manager') then raise exception 'Access denied' using errcode='42501'; end if;
  insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(p_org,p_group,p_target,p_preset)
  on conflict(group_id,principal_id) do update set preset=excluded.preset;
 elsif p_command='revoke_role' then
  if p_preset is not null or prior is null then raise exception 'Invalid request' using errcode='22023'; end if;
  delete from tw_identity.group_grants where org_id=p_org and group_id=p_group and principal_id=p_target;
 elsif p_command='transfer_owner' then
  if r<>'Owner' or p_preset is not null or prior is null then raise exception 'Access denied' using errcode='42501'; end if;
  update tw_identity.group_grants set preset='Manager' where org_id=p_org and group_id=p_group and principal_id=a;
  update tw_identity.group_grants set preset='Owner' where org_id=p_org and group_id=p_group and principal_id=p_target;
  update tw_identity.groups set owner_id=p_target where org_id=p_org and id=p_group;
 else raise exception 'Invalid command' using errcode='22023';
 end if;
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,subject_principal_id,previous_group_role,new_group_role,group_revision)
 values(a,p_org,'group_'||p_command,p_group,p_target,prior,
 case when p_command='transfer_owner' then 'Owner' when p_command='assign_role' then p_preset else null end,g.revision+1);
 if p_command='transfer_owner' then
  insert into tw_identity.audit(actor_id,org_id,event,target_id,subject_principal_id,previous_group_role,new_group_role,group_revision)
  values(a,p_org,'group_owner_demoted',p_group,a,'Owner','Manager',g.revision+1);
 end if;
 return tw_identity.group_directory_detail(p_org,p_group);
end $$;

-- Organization revocation invalidates group snapshots as well as deleting grants.
create or replace function tw_identity.revoke_member(p_org uuid,p_target uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 perform tw_identity.require_owner(p_org,a);
 if a=p_target or exists(select 1 from tw_identity.groups where org_id=p_org and owner_id=p_target) then raise exception 'Transfer ownership first' using errcode='22023'; end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,subject_principal_id,previous_group_role,new_group_role,group_revision)
 select a,p_org,'group_role_revoked_by_org',g.id,p_target,r.preset,null,g.revision+1
 from tw_identity.group_grants r join tw_identity.groups g on g.org_id=r.org_id and g.id=r.group_id
 where r.org_id=p_org and r.principal_id=p_target;
 update tw_identity.groups g set revision=g.revision+1 where g.org_id=p_org and exists(select 1 from tw_identity.group_grants r where r.org_id=p_org and r.group_id=g.id and r.principal_id=p_target);
 delete from tw_identity.group_grants where org_id=p_org and principal_id=p_target;
 update tw_identity.memberships set status='revoked',can_create_groups=false where org_id=p_org and principal_id=p_target and status='active';
 if not found then raise exception 'Member unavailable' using errcode='42501'; end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'membership_revoked',p_target);
 return tw_identity.org_projection(p_org,a);
end $$;

revoke all on function tw_identity.group_directory_lock(uuid,uuid),tw_identity.group_directory_summary(uuid,uuid,uuid),tw_identity.group_directory_list(uuid),tw_identity.group_directory_detail(uuid,uuid),tw_identity.group_directory_create(uuid,text,uuid),tw_identity.group_directory_command(uuid,uuid,integer,text,uuid,text) from public,anon,authenticated;
grant execute on function tw_identity.group_directory_list(uuid),tw_identity.group_directory_detail(uuid,uuid),tw_identity.group_directory_create(uuid,text,uuid),tw_identity.group_directory_command(uuid,uuid,integer,text,uuid,text) to authenticated;
create function public.tw_c3_group_directory_list(p_org uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.group_directory_list(p_org)$$;
create function public.tw_c3_group_directory_detail(p_org uuid,p_group uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.group_directory_detail(p_org,p_group)$$;
create function public.tw_c3_group_directory_create(p_org uuid,p_name text,p_key uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.group_directory_create(p_org,p_name,p_key)$$;
create function public.tw_c3_group_directory_command(p_org uuid,p_group uuid,p_revision integer,p_command text,p_target uuid,p_preset text) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.group_directory_command(p_org,p_group,p_revision,p_command,p_target,p_preset)$$;
revoke all on function public.tw_c3_group_directory_list(uuid),public.tw_c3_group_directory_detail(uuid,uuid),public.tw_c3_group_directory_create(uuid,text,uuid),public.tw_c3_group_directory_command(uuid,uuid,integer,text,uuid,text) from public,anon,authenticated;
grant execute on function public.tw_c3_group_directory_list(uuid),public.tw_c3_group_directory_detail(uuid,uuid),public.tw_c3_group_directory_create(uuid,text,uuid),public.tw_c3_group_directory_command(uuid,uuid,integer,text,uuid,text) to authenticated;
-- Supabase public-schema default privileges may include service_role.
-- Restrict only these new functions, not existing C2 or global ACL defaults.
-- Conditional role support also keeps the optional vanilla fixture usable.
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.group_directory_lock(uuid,uuid),tw_identity.group_directory_summary(uuid,uuid,uuid),tw_identity.group_directory_list(uuid),tw_identity.group_directory_detail(uuid,uuid),tw_identity.group_directory_create(uuid,text,uuid),tw_identity.group_directory_command(uuid,uuid,integer,text,uuid,text) from service_role';
  execute 'revoke all on function public.tw_c3_group_directory_list(uuid),public.tw_c3_group_directory_detail(uuid,uuid),public.tw_c3_group_directory_create(uuid,text,uuid),public.tw_c3_group_directory_command(uuid,uuid,integer,text,uuid,text) from service_role';
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where ((n.nspname='public' and p.proname like 'tw_c3_group_directory_%') or (n.nspname='tw_identity' and p.proname like 'group_directory_%'))
   and has_function_privilege('service_role',p.oid,'EXECUTE'))
  then raise exception 'C3 service role boundary assertion failed';end if;
 end if;
end $$;
do $$
begin
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'tw_c3_group_directory_%' and (p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or not has_function_privilege('authenticated',p.oid,'EXECUTE'))) then raise exception 'RPC boundary assertion failed'; end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'tw_c3_group_directory_%')<>4
 or (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname like 'group_directory_%')<>6
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname like 'group_directory_%' and
  (not p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or
   has_function_privilege('authenticated',p.oid,'EXECUTE') is distinct from (p.proname in ('group_directory_list','group_directory_detail','group_directory_create','group_directory_command'))))
 then raise exception 'C3 private function boundary assertion failed';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and (not c.relrowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) then raise exception 'Table boundary assertion failed'; end if;
end $$;
commit;
