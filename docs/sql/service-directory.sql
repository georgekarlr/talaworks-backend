-- The portal is opt-in. No existing groups, rules or applicant grants are changed.
set local lock_timeout='4s';
create table tw_identity.portal_profiles_v1(
 org_id uuid primary key references tw_identity.organizations(id) on delete cascade,
 revision int not null default 0, published boolean not null default false,
 description text not null default '' check(length(description)<=600),
 logo text not null default '' check(length(logo)<=9000 and (logo='' or logo ~ '^data:image/jpeg;base64,/9j/[A-Za-z0-9+/]+=*$'))
);
create table tw_identity.portal_services_v1(
 org_id uuid not null references tw_identity.portal_profiles_v1 on delete cascade,
 group_id uuid primary key, foreign key(org_id,group_id) references tw_identity.groups(org_id,id) on delete cascade,
 visibility text not null check(visibility in ('public','unlisted','private')),
 category text not null check(length(category) between 1 and 60),
 summary text not null check(length(summary) between 1 and 500),
 requirements text not null check(length(requirements)<=1200),
 eligibility text not null check(length(eligibility)<=500),
 estimate text not null check(length(estimate)<=90)
);
create index portal_org_v1 on tw_identity.portal_services_v1(org_id,visibility);
create table tw_identity.portal_favorites_v1(
 viewer uuid references tw_identity.principals on delete cascade,
 group_id uuid references tw_identity.portal_services_v1 on delete cascade,
 primary key(viewer,group_id)
);
create index favorite_group_v1 on tw_identity.portal_favorites_v1(group_id);
alter table tw_identity.portal_profiles_v1 enable row level security;
alter table tw_identity.portal_services_v1 enable row level security;
alter table tw_identity.portal_favorites_v1 enable row level security;
revoke all on tw_identity.portal_profiles_v1,tw_identity.portal_services_v1,tw_identity.portal_favorites_v1 from public,anon,authenticated;

-- Keep the original direct intake link subject to the same allowlist as a private listing.
create function tw_identity.guard_private_portal_v1() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.eligibility_mode is distinct from 'allowlist' and exists(
  select from tw_identity.portal_services_v1 where group_id=new.group_id and visibility='private'
 ) then raise exception 'Change private visibility before opening eligibility' using errcode='23514';end if;
 return new;
end$$;
revoke all on function tw_identity.guard_private_portal_v1() from public,anon,authenticated;
create trigger portal_eligibility after insert or update of eligibility_mode on tw_identity.group_intake_settings
 for each row execute function tw_identity.guard_private_portal_v1();

-- Only owner-written display fields leave the private schema. Never project form answers,
-- intake instructions, applicant IDs, storage credentials or internal group roles.
create view tw_identity.portal_catalog_v1 with (security_barrier=true) as
 select s.*,g.name as title,o.name as organization,p.description,p.logo,
  i.eligibility_mode='allowlist' as restricted,
  exists(select from tw_identity.attachment_rule_versions f where f.org_id=g.org_id and f.group_id=g.id and f.rule_version=r.version) as files,
  tw_identity.intake_allows_v1(g.org_id,g.id) as available
 from tw_identity.portal_services_v1 s
 join tw_identity.portal_profiles_v1 p on p.org_id=s.org_id and p.published
 join tw_identity.organizations o on o.id=s.org_id and o.status='active'
 join tw_identity.groups g on g.id=s.group_id and g.org_id=o.id and g.status='active'
 join tw_identity.group_intake_settings i on i.group_id=g.id and i.org_id=o.id
 join lateral (select version from tw_identity.intake_rule_versions where org_id=o.id and group_id=g.id order by version desc limit 1) r on true
 where exists(select from tw_billing_private.annual_term_v1(o.id))
 and exists(select from tw_identity.data_intake_gate where enabled);
revoke all on tw_identity.portal_catalog_v1 from public,anon,authenticated;

create function tw_identity.browse_services_v1(q jsonb,a uuid) returns jsonb
 language plpgsql stable security definer set search_path='' as $$
declare
 org uuid:=(q->>'organizationId')::uuid; grp uuid:=(q->>'groupId')::uuid;
 term text:=lower(btrim(coalesce(q->>'search',''))); cat text:=coalesce(q->>'category','');
 pg integer:=coalesce((q->>'page')::int,0); saved boolean:=coalesce((q->>'favorites')::boolean,false);
 profile jsonb;result jsonb;
begin
 if pg not between 0 and 100000 or length(term)>100 or length(cat)>60 or (saved and a is null)
  or (grp is not null and org is not null) then raise exception 'Invalid filter' using errcode='22023';end if;
 if org is not null then
  select jsonb_build_object('organizationId',o.id,'name',o.name,'description',p.description,'logo',p.logo)
  into profile from tw_identity.portal_profiles_v1 p join tw_identity.organizations o on o.id=p.org_id
  where o.id=org and p.published and o.status='active' and exists(select from tw_billing_private.annual_term_v1(o.id));
 end if;
 with visible as materialized (
  select c.*,f.viewer is not null as favorite from tw_identity.portal_catalog_v1 c
  left join tw_identity.portal_favorites_v1 f on f.viewer=a and f.group_id=c.group_id
  where (org is null or c.org_id=org) and (grp is null or c.group_id=grp)
   and (not saved or f.viewer is not null)
   and (c.visibility='public' or ((grp is not null or saved) and
    (c.visibility='unlisted' or (c.restricted and exists(select from tw_identity.group_applicants x
      where x.org_id=c.org_id and x.group_id=c.group_id and x.principal_id=a)))))
 ), matches as (
  select * from visible where (cat='' or category=cat) and
    (term='' or strpos(lower(concat_ws(' ',title,organization,category,summary)),term)>0)
 ), page as (select * from matches order by lower(title),organization,group_id limit 12 offset pg*12)
 select jsonb_build_object('profile',profile,'total',(select count(*) from matches),
  'categories',coalesce((select jsonb_agg(category) from (select distinct category from visible order by category limit 500) v),'[]'),
  'items',coalesce((select jsonb_agg(jsonb_build_object(
   'organizationId',org_id,'organization',organization,'groupId',group_id,'title',title,'logo',logo,
   'category',category,'summary',summary,'requirements',requirements,'eligibility',eligibility,
   'estimate',estimate,'restricted',restricted,'files',files,'available',available,'favorite',favorite
  ) order by lower(title),organization,group_id) from page),'[]')) into result;
 return result;
end$$;
revoke all on function tw_identity.browse_services_v1(jsonb,uuid) from public,anon,authenticated;

create function public.tw_directory_public_v1(p_input jsonb) returns jsonb
 language sql stable security definer set search_path='' as $$
 select tw_identity.browse_services_v1(p_input,null)
$$;
revoke all on function public.tw_directory_public_v1(jsonb) from public,anon,authenticated;
grant execute on function public.tw_directory_public_v1(jsonb) to anon,authenticated;

create function public.tw_directory_v1(p_input jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare
 a uuid:=tw_identity.actor();cmd text:=p_input->>'action';
 org uuid:=(p_input->>'organizationId')::uuid;grp uuid:=(p_input->>'groupId')::uuid;
 rev int; mode text; vis text:=p_input->>'visibility';result jsonb;
begin
 if a is null then raise exception 'Denied' using errcode='42501';end if;
 if cmd='browse' then return tw_identity.browse_services_v1(p_input,a);end if;
 if cmd='favorite' and grp is not null and jsonb_typeof(p_input->'save')='boolean' then
  if (p_input->>'save')::boolean then
   if (tw_identity.browse_services_v1(jsonb_build_object('groupId',grp),a)->>'total')::int<>1 then
    raise exception 'Unavailable' using errcode='42501';end if;
   insert into tw_identity.portal_favorites_v1 values(a,grp) on conflict do nothing;
  else delete from tw_identity.portal_favorites_v1 where viewer=a and group_id=grp;end if;
  return jsonb_build_object('groupId',grp,'saved',p_input->'save');
 end if;
 perform tw_identity.require_owner(org,a);
 if cmd in ('profile','service') then
  insert into tw_identity.portal_profiles_v1(org_id) values(org) on conflict do nothing;
  select revision into rev from tw_identity.portal_profiles_v1 where org_id=org for update;
  if (p_input->>'revision')::int is distinct from rev then raise exception 'Refresh' using errcode='40001';end if;
  if cmd='profile' and jsonb_typeof(p_input->'published')='boolean' then
   update tw_identity.portal_profiles_v1 set revision=rev+1,description=btrim(p_input->>'description'),
    logo=p_input->>'logo',published=(p_input->>'published')::boolean where org_id=org;
  elsif cmd='service' and vis in ('private','public','unlisted') then
   select i.eligibility_mode into mode from tw_identity.groups g join tw_identity.group_intake_settings i
    on i.org_id=g.org_id and i.group_id=g.id where g.org_id=org and g.id=grp and g.status<>'archived'
    for update of g,i;
   if not found or (vis='private' and mode is distinct from 'allowlist') then
    raise exception 'Check group eligibility' using errcode='23514';end if;
   insert into tw_identity.portal_services_v1 values(org,grp,vis,btrim(p_input->>'category'),
    btrim(p_input->>'summary'),btrim(p_input->>'requirements'),btrim(p_input->>'eligibility'),btrim(p_input->>'estimate'))
    on conflict(group_id) do update set visibility=excluded.visibility,category=excluded.category,summary=excluded.summary,
    requirements=excluded.requirements,eligibility=excluded.eligibility,estimate=excluded.estimate;
   update tw_identity.portal_profiles_v1 set revision=rev+1 where org_id=org;
  else raise exception 'Invalid command' using errcode='22023';end if;
 elsif cmd is distinct from 'manage' then raise exception 'Invalid request' using errcode='22023';end if;
 select jsonb_build_object('organizationId',o.id,'name',o.name,'revision',coalesce(p.revision,0),
  'description',coalesce(p.description,''),'published',coalesce(p.published,false),'logo',coalesce(p.logo,''),
  'groups',coalesce((select jsonb_agg(jsonb_build_object('groupId',g.id,'title',g.name,
   'configured',s.group_id is not null,'visibility',coalesce(s.visibility,'unlisted'),
   'category',coalesce(s.category,''),'summary',coalesce(s.summary,''),'requirements',coalesce(s.requirements,''),
   'eligibility',coalesce(s.eligibility,''),'estimate',coalesce(s.estimate,''),
   'restricted',i.eligibility_mode='allowlist','ready',g.status='active' and exists(
    select from tw_identity.intake_rule_versions v where v.group_id=g.id and v.org_id=o.id)
  ) order by g.name,g.id) from tw_identity.groups g
   join tw_identity.group_intake_settings i on i.org_id=g.org_id and i.group_id=g.id
   left join tw_identity.portal_services_v1 s on s.group_id=g.id and s.org_id=g.org_id
   where g.org_id=o.id and g.status<>'archived'),'[]'))
 into result from tw_identity.organizations o left join tw_identity.portal_profiles_v1 p on o.id=p.org_id where o.id=org;
 return result;
end$$;
revoke all on function public.tw_directory_v1(jsonb) from public,anon,authenticated;
grant execute on function public.tw_directory_v1(jsonb) to authenticated;
notify pgrst,'reload schema';
