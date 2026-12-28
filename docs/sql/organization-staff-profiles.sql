-- After assignment-follow-up.sql. Staff identities are scoped to active organization memberships.
set local lock_timeout='4s';
create table tw_identity.organization_staff_v1(
 org_id uuid not null, staff uuid not null, revision integer not null check(revision>0), details jsonb not null,
 primary key(org_id,staff), foreign key(org_id,staff) references tw_identity.memberships(org_id,principal_id)
);
create unique index organization_employee_id_v1 on tw_identity.organization_staff_v1(org_id,lower(details->>'employeeId'))
 where details->>'employeeId'<>'';
alter table tw_identity.organization_staff_v1 enable row level security;
revoke all on tw_identity.organization_staff_v1 from public,anon,authenticated,service_role;

create function pg_temp.profile_patch(n text,needle text,replacement text) returns void language plpgsql as $$
declare original text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if array_length(string_to_array(original,needle),1) is distinct from 2 then raise exception 'Unexpected staff profile dependency %',n;end if;
 execute replace(original,needle,replacement);
end $$;
select pg_temp.profile_patch('database_quota_scope_v1',$a$'staff_names_v1'$a$,$b$'organization_staff_v1','staff_names_v1'$b$);
select pg_temp.profile_patch('account_database_quota_v1',$a$'staff_names_v1'$a$,$b$'organization_staff_v1','staff_names_v1'$b$);
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.organization_staff_v1
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.organization_staff_v1
 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();

create function tw_identity.valid_staff_details_v1(d jsonb) returns boolean
 language sql immutable set search_path='' as $$
 select jsonb_typeof(d)='object' and d-array['fullName','position','department','employeeId','email','showName','showId','showEmail']='{}'
  and not exists(select from unnest(array['fullName','position','department','employeeId','email']) k
   where jsonb_typeof(d->k) is distinct from 'string' or btrim(d->>k)<>d->>k or (d->>k) ~ '[[:cntrl:]]'
    or length(d->>k)>case k when 'email' then 150 when 'employeeId' then 40 else 80 end)
  and not exists(select from unnest(array['showName','showId','showEmail']) k where jsonb_typeof(d->k) is distinct from 'boolean')
  and concat(d->>'fullName',d->>'position',d->>'department',d->>'employeeId') !~ '@'
  and (d->>'email'='' or d->>'email' ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')
  and (d->>'fullName'<>'' or d->'showName'='false')
  and (d->>'employeeId'<>'' or d->'showId'='false')
  and (d->>'email'<>'' or d->'showEmail'='false')
$$;

create function public.tw_organization_staff_v1(p_input jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();o uuid:=(p_input->>'organizationId')::uuid; who uuid:=(p_input->>'staff')::uuid;
 writing boolean:=p_input->>'action'='save'; owner_access boolean; current_rev int; d jsonb;
begin
 if a is null or o is null or who is null or octet_length(p_input::text)>5200 or coalesce(p_input->>'action','') not in ('read','save')
  or p_input-array['action','organizationId','staff','revision','details','confirm']<>'{}'
  then raise exception 'Invalid staff profile request' using errcode='22023';end if;
 if writing then perform tw_identity.require_owner(o,a);end if;
 select owner_id=a into owner_access from tw_identity.organizations where id=o and status='active';
 if owner_access is null or (not owner_access and (writing or who<>a)) or tw_identity.member_of(o,a) is not true
  or not exists(select from tw_identity.memberships m join tw_identity.principals p on p.id=m.principal_id
    where m.org_id=o and m.principal_id=who and m.status='active' and p.state='active')
  then raise exception 'Active membership required' using errcode='42501';end if;
 select revision,details into current_rev,d from tw_identity.organization_staff_v1 where org_id=o and staff=who;
 current_rev:=coalesce(current_rev,0);
 if writing then
  if p_input->'confirm' is distinct from 'true'::jsonb or tw_identity.valid_staff_details_v1(p_input->'details') is not true
   then raise exception 'Check staff profile fields' using errcode='22023';end if;
  if p_input->'revision' is distinct from to_jsonb(current_rev) then raise exception 'Refresh staff profile' using errcode='40001';end if;
  d:=p_input->'details';
  current_rev:=current_rev+1;
  insert into tw_identity.organization_staff_v1 values(o,who,current_rev,d)
   on conflict(org_id,staff) do update set details=excluded.details,revision=excluded.revision;
  insert into tw_identity.audit(actor_id,org_id,target_id,subject_principal_id,event)
   values(a,o,who,who,'organization_staff_profile_saved');
 end if;
 return jsonb_build_object('organizationId',o,'staff',who,'revision',current_rev,'canEdit',owner_access,'details',d);
end $$;
revoke all on function public.tw_organization_staff_v1(jsonb) from public,anon,authenticated,service_role;
grant execute on function public.tw_organization_staff_v1(jsonb) to authenticated;

-- Both primary and temporary handlers use the same disclosure rules. Never
-- substitute a sign-in email for a staff profile or an approved public name.
create function tw_identity.staff_identity_v1(o uuid,g uuid,who uuid,internal boolean) returns jsonb
 language sql strict stable set search_path='' as $$
 with member as (
  select k.preset::text as role_name,n.label,p.details d
  from tw_identity.group_grants k
  join tw_identity.memberships m on m.org_id=o and m.principal_id=who and m.status='active'
  join tw_identity.principals u on u.id=who and u.state='active'
  left join tw_identity.organization_staff_v1 p on p.org_id=o and p.staff=who
  left join tw_identity.staff_names_v1 n on n.org_id=o and n.group_id=g and n.staff=who
  where k.org_id=o and k.group_id=g and k.principal_id=who
 )
 select jsonb_strip_nulls(jsonb_build_object(
  'name',coalesce(case when internal then nullif(d->>'fullName','') end,label,
    case when d->'showName'='true' then nullif(d->>'fullName','') end,
    coalesce(case when internal then role_name end,'Staff')||' · '||upper(left(md5(g::text||who::text),6))),
  'position',nullif(d->>'position',''),'department',nullif(d->>'department',''),
  'role',case when internal then role_name end,
  'employeeId',case when internal or d->'showId'='true' then nullif(d->>'employeeId','') end,
  'email',case when internal or d->'showEmail'='true' then nullif(d->>'email','') end
 )) from (values(1)) base(x) left join member on true
$$;
create or replace function tw_identity.staff_label_v1(o uuid,g uuid,who uuid) returns text
 language sql stable strict set search_path='' as $$
 select tw_identity.staff_identity_v1(o,g,who,false)->>'name'
$$;
revoke all on function tw_identity.valid_staff_details_v1(jsonb),
 tw_identity.staff_identity_v1(uuid,uuid,uuid,boolean) from public,anon,authenticated,service_role;

-- Treat the actual applicant as public even if they request a staff timeline.
select pg_temp.profile_patch('receipt_assignment_v1',
 $a$declare person uuid;backup_id uuid;$a$,
 $b$declare person uuid;backup_id uuid;staff_view boolean;primary_info jsonb;backup_info jsonb;$b$);
select pg_temp.profile_patch('receipt_assignment_v1',
 $a$return jsonb_strip_nulls(jsonb_build_object('kind','assigned',
  'name',tw_identity.staff_label_v1(s.org_id,s.group_id,person),
  'cover',tw_identity.staff_label_v1(s.org_id,s.group_id,backup_id),
  'mine',case when not personal and person=viewer then true end,
  'coverMine',case when not personal and backup_id=viewer then true end));$a$,
 $b$staff_view:=coalesce(not personal and viewer<>s.applicant_id and viewer=tw_identity.actor()
    and tw_identity.member_of(s.org_id,viewer) and tw_identity.stage_access_v1(s,viewer)>0,false);
 primary_info:=tw_identity.staff_identity_v1(s.org_id,s.group_id,person,staff_view);
 backup_info:=tw_identity.staff_identity_v1(s.org_id,s.group_id,backup_id,staff_view);
 return jsonb_strip_nulls(jsonb_build_object('kind','assigned',
  'name',primary_info->>'name','details',nullif(primary_info-'name','{}'::jsonb),
  'cover',backup_info->>'name','coverDetails',nullif(backup_info-'name','{}'::jsonb),
  'mine',case when staff_view and person=viewer then true end,
  'coverMine',case when staff_view and backup_id=viewer then true end));$b$);

-- Reuse the existing directory scopes. No profile contacts are added to the directory.
select pg_temp.profile_patch('org_projection',$a$'displayName',u.email,'email',u.email$a$,
 $b$'displayName',coalesce((select nullif(sp.details->>'fullName','') from tw_identity.organization_staff_v1 sp
  where sp.org_id=m.org_id and sp.staff=m.principal_id and m.status='active'),u.email),'email',u.email$b$);
select pg_temp.profile_patch('group_directory_detail',$a$'displayName',u.email,'preset'$a$,
 $b$'displayName',coalesce((select nullif(sp.details->>'fullName','') from tw_identity.organization_staff_v1 sp
  where sp.org_id=m.org_id and sp.staff=m.principal_id),u.email),'preset'$b$);
select pg_temp.profile_patch('group_directory_detail',$a$'displayName',u.email) order by m.principal_id$a$,
 $b$'displayName',coalesce((select nullif(sp.details->>'fullName','') from tw_identity.organization_staff_v1 sp
  where sp.org_id=m.org_id and sp.staff=m.principal_id),u.email)) order by m.principal_id$b$);
