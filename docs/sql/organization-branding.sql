-- Branding is opt-in. A portal profile owns the only copy of the logo.
set local lock_timeout='4s';
alter table tw_identity.portal_profiles_v1 add column branding jsonb;
alter table tw_identity.portal_profiles_v1 add constraint valid_branding_v1 check (
 branding is null or (
 jsonb_typeof(branding)='object' and octet_length(branding::text)<=4096
 and branding ?& array['color','header','layout','receipt','tagline','intro','note']
 and branding-array['color','header','layout','receipt','tagline','intro','note']='{}'::jsonb
 and jsonb_typeof(branding->'color')='string' and branding->>'color' ~ '^#[a-fA-F0-9]{6}$'
 and jsonb_typeof(branding->'header')='string' and branding->>'header' in ('banner','simple')
 and jsonb_typeof(branding->'layout')='string' and branding->>'layout' in ('cards','list')
 and jsonb_typeof(branding->'receipt')='string' and branding->>'receipt' in ('reference','compact')
 and jsonb_typeof(branding->'tagline')='string' and length(branding->>'tagline')<=90
 and jsonb_typeof(branding->'intro')='string' and length(branding->>'intro')<=300
 and jsonb_typeof(branding->'note')='string' and length(branding->>'note')<=240
 ));

-- Enroll the profile in the existing byte counter before the first profile write.
do $quota$
declare signature regprocedure; src text; needle text:=$s$'group_routing_v1',$s$;
begin
 if exists(select from tw_identity.portal_profiles_v1) then
  raise exception 'Existing profiles require a quota baseline before enrollment';end if;
 foreach signature in array array['tw_identity.account_database_quota_v1()'::regprocedure,
   'tw_identity.database_quota_scope_v1(text,jsonb)'::regprocedure] loop
  src:=pg_get_functiondef(signature);
  if strpos(src,needle)=0 or strpos(src,'portal_profiles_v1')<>0 then raise exception 'Unexpected quota mapping';end if;
  execute replace(src,needle,needle||quote_literal('portal_profiles_v1')||',');
 end loop;
end$quota$;
create trigger zz_database_quota_v1 after insert or delete or update on tw_identity.portal_profiles_v1
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.portal_profiles_v1
 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();

-- Keep form and receipt notes out of public directory responses.
create function tw_identity.public_appearance_v1(p_org uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select branding-array['intro','note'] from tw_identity.portal_profiles_v1
 where org_id=p_org and published;
$$;
revoke all on function tw_identity.public_appearance_v1(uuid) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION tw_identity.browse_services_v1(q jsonb, a uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 org uuid:=(q->>'organizationId')::uuid; grp uuid:=(q->>'groupId')::uuid;
 term text:=lower(btrim(coalesce(q->>'search',''))); cat text:=coalesce(q->>'category','');
 pg integer:=coalesce((q->>'page')::int,0); saved boolean:=coalesce((q->>'favorites')::boolean,false);
 profile jsonb;result jsonb;
begin
 if pg not between 0 and 100000 or length(term)>100 or length(cat)>60 or (saved and a is null)
  or (grp is not null and org is not null) then raise exception 'Invalid filter' using errcode='22023';end if;
 if org is not null then
  select jsonb_build_object('organizationId',o.id,'name',o.name,'description',p.description,'logo',p.logo,'branding',tw_identity.public_appearance_v1(o.id))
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
   'organizationId',org_id,'organization',organization,'groupId',group_id,'title',title,'logo',logo,'branding',tw_identity.public_appearance_v1(org_id),
   'category',category,'summary',summary,'requirements',requirements,'eligibility',eligibility,
   'estimate',estimate,'restricted',restricted,'files',files,'available',available,'favorite',favorite
  ) order by lower(title),organization,group_id) from page),'[]')) into result;
 return result;
end$function$;

CREATE OR REPLACE FUNCTION public.tw_directory_v1(p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 if cmd='appearance' then
  -- No form answers, receipt metadata, case status or membership lists are returned.
  if org is null or grp is null then raise exception 'Invalid request' using errcode='22023';end if;
  if (p_input ? 'submissionId' and exists(
     select from tw_identity.data_submissions s where s.id=(p_input->>'submissionId')::uuid
     and s.org_id=org and s.group_id=grp and (
      (s.applicant_id=a and s.status in ('draft','submitted'))
      or (s.status='submitted' and tw_identity.member_of(org,a) and tw_identity.stage_access_v1(s,a)>0))))
   or (not (p_input ? 'submissionId') and tw_identity.native_applicant_eligible(org,grp)) then
   select jsonb_build_object('name',o.name,'logo',p.logo,'branding',p.branding)
    into result from tw_identity.portal_profiles_v1 p join tw_identity.organizations o on p.org_id=o.id
    where p.org_id=org and o.status='active' and p.branding is not null;
  end if;
  return jsonb_build_object('organizationId',org,'groupId',grp,'appearance',result);
 end if;
 perform tw_identity.require_owner(org,a);
 if cmd in ('profile','service','brand') then
  insert into tw_identity.portal_profiles_v1(org_id) values(org) on conflict do nothing;
  select revision into rev from tw_identity.portal_profiles_v1 where org_id=org for update;
  if (p_input->>'revision')::int is distinct from rev then raise exception 'Refresh' using errcode='40001';end if;
  if cmd='brand' and p_input ? 'branding' then
   update tw_identity.portal_profiles_v1 set revision=rev+1,
     branding=nullif(p_input->'branding','null'::jsonb) where org_id=org;
  elsif cmd='profile' and jsonb_typeof(p_input->'published')='boolean' then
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
  'branding',p.branding,'description',coalesce(p.description,''),'published',coalesce(p.published,false),'logo',coalesce(p.logo,''),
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
end$function$;
notify pgrst,'reload schema';
