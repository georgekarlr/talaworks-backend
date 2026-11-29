-- Reviewable online pilot schema, not applied. Keep tw_core OUT of exposed Data API schemas.
-- First milestone: native verified accounts; owner-only org/group creation, data-only intake and status-only review.
begin;
create schema tw_core;
revoke all on schema tw_core from public, anon, authenticated;
grant usage on schema tw_core to authenticated;
create function tw_core.real_user() returns boolean language sql stable security invoker set search_path = '' as $$
 select auth.uid() is not null and coalesce(auth.jwt()->>'is_anonymous','false') = 'false';
$$;
revoke all on function tw_core.real_user() from public, anon;
grant execute on function tw_core.real_user() to authenticated;
create table tw_core.organizations (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null references auth.users(id) on delete restrict default auth.uid(),
 name text not null check(length(btrim(name)) between 1 and 120), created_at timestamptz not null default now(),
 unique(id,owner_id)
);
create table tw_core.groups (
 id uuid primary key default gen_random_uuid(), organization_id uuid not null,
 owner_id uuid not null default auth.uid(), name text not null check(length(btrim(name)) between 1 and 120),
 description text not null default '' check(length(description)<=2000), shared boolean not null default false,
 created_at timestamptz not null default now(),
 foreign key (organization_id,owner_id) references tw_core.organizations(id,owner_id) on delete restrict,
 unique(id,organization_id)
);
create table tw_core.submissions (
 id uuid primary key default gen_random_uuid(), group_id uuid not null, organization_id uuid not null,
 applicant_id uuid not null references auth.users(id) on delete restrict default auth.uid(),
 request_id uuid not null, tracking_reference uuid not null unique default gen_random_uuid(),
 title text not null check(length(btrim(title)) between 1 and 120),
 details text not null check(length(btrim(details)) between 1 and 8000),
 status text not null default 'submitted' check(status in ('submitted','in_review','approved','rejected','completed')),
 revision integer not null default 0 check(revision>=0), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 foreign key(group_id,organization_id) references tw_core.groups(id,organization_id) on delete restrict,
 unique(group_id,applicant_id,request_id)
);
create unique index tw_one_open_case on tw_core.submissions(group_id,applicant_id) where status in ('submitted','in_review','approved');
create index tw_group_owner_idx on tw_core.groups(owner_id,organization_id);
create index tw_submission_applicant_idx on tw_core.submissions(applicant_id,created_at desc);
create index tw_submission_org_idx on tw_core.submissions(organization_id,created_at desc);
create table tw_core.case_events (
 id uuid primary key default gen_random_uuid(), submission_id uuid not null references tw_core.submissions(id) on delete restrict,
 actor_id uuid not null default auth.uid(), action text not null check(action in ('submitted','start_review','approve','reject','complete')),
 reason text not null default '' check(length(reason)<=1000), created_at timestamptz not null default now()
);
create index tw_event_case_idx on tw_core.case_events(submission_id,created_at);
alter table tw_core.organizations enable row level security;
alter table tw_core.groups enable row level security;
alter table tw_core.submissions enable row level security;
alter table tw_core.case_events enable row level security;
revoke all on all tables in schema tw_core from public, anon, authenticated;
grant select on all tables in schema tw_core to authenticated;
grant insert(name) on tw_core.organizations to authenticated;
grant insert(organization_id,name,description,shared) on tw_core.groups to authenticated;
grant insert(group_id,organization_id,request_id,title,details) on tw_core.submissions to authenticated;
grant update(status,revision,updated_at) on tw_core.submissions to authenticated;
grant insert(submission_id,action,reason) on tw_core.case_events to authenticated;
create policy org_read on tw_core.organizations for select to authenticated using (tw_core.real_user() and owner_id=(select auth.uid()));
create policy org_insert on tw_core.organizations for insert to authenticated with check (tw_core.real_user() and owner_id=(select auth.uid()));
create policy group_read on tw_core.groups for select to authenticated using(tw_core.real_user() and (owner_id=(select auth.uid()) or shared));
create policy group_insert on tw_core.groups for insert to authenticated with check(tw_core.real_user() and owner_id=(select auth.uid()) and exists(select 1 from tw_core.organizations o where o.id=organization_id and o.owner_id=(select auth.uid())));
create policy case_read on tw_core.submissions for select to authenticated using(tw_core.real_user() and (applicant_id=(select auth.uid()) or exists(select 1 from tw_core.groups g where g.id=group_id and g.organization_id=tw_core.submissions.organization_id and g.owner_id=(select auth.uid()))));
create policy case_insert on tw_core.submissions for insert to authenticated with check(tw_core.real_user() and applicant_id=(select auth.uid()) and status='submitted' and revision=0 and exists(select 1 from tw_core.groups g where g.id=group_id and g.organization_id=tw_core.submissions.organization_id and (g.shared or g.owner_id=(select auth.uid()))));
create policy case_update on tw_core.submissions for update to authenticated using(tw_core.real_user() and applicant_id<>(select auth.uid()) and exists(select 1 from tw_core.groups g where g.id=group_id and g.organization_id=tw_core.submissions.organization_id and g.owner_id=(select auth.uid()))) with check(tw_core.real_user() and applicant_id<>(select auth.uid()) and exists(select 1 from tw_core.groups g where g.id=group_id and g.organization_id=tw_core.submissions.organization_id and g.owner_id=(select auth.uid())));
create policy event_read on tw_core.case_events for select to authenticated using(tw_core.real_user() and exists(select 1 from tw_core.submissions s where s.id=submission_id));
create policy event_insert on tw_core.case_events for insert to authenticated with check(tw_core.real_user() and actor_id=(select auth.uid()) and exists(select 1 from tw_core.submissions s where s.id=submission_id and ((action='submitted' and s.applicant_id=(select auth.uid())) or (action<>'submitted' and s.applicant_id<>(select auth.uid()) and exists(select 1 from tw_core.groups g where g.id=s.group_id and g.owner_id=(select auth.uid()))))));
-- These invoker functions are the only exposed application API. No privileged key or definer.
create function public.tw_online_version() returns text language sql stable security invoker set search_path='' as $$select '1'::text$$;
create function public.tw_list_organizations() returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(o) order by o.created_at),'[]'::jsonb) from (select id,name,created_at from tw_core.organizations order by created_at limit 100) o
$$;
create function public.tw_create_organization(p_name text) returns jsonb language plpgsql security invoker set search_path='' as $$
declare r tw_core.organizations;
begin insert into tw_core.organizations(name) values(btrim(p_name)) returning * into r; return jsonb_build_object('id',r.id,'name',r.name,'created_at',r.created_at); end;$$;
create function public.tw_list_groups(p_org uuid) returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(g) order by g.created_at),'[]'::jsonb) from (select id,organization_id,name,description,shared,created_at from tw_core.groups where organization_id=p_org and owner_id=auth.uid() order by created_at limit 100) g
$$;
create function public.tw_create_group(p_org uuid,p_name text,p_description text,p_shared boolean) returns jsonb language plpgsql security invoker set search_path='' as $$
declare r tw_core.groups;
begin insert into tw_core.groups(organization_id,name,description,shared) values(p_org,btrim(p_name),coalesce(p_description,''),coalesce(p_shared,false)) returning * into r;
return jsonb_build_object('id',r.id,'organization_id',r.organization_id,'name',r.name,'description',r.description,'shared',r.shared,'created_at',r.created_at); end;$$;
create function public.tw_get_intake(p_group uuid) returns jsonb language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('id',g.id,'name',g.name,'description',g.description,'shared',g.shared) from tw_core.groups g where id=p_group
$$;
-- JSON projection has no applicant identifier for applicant or staff; staff action permission is computed.
create function tw_core.project_case(s tw_core.submissions) returns jsonb language sql stable security invoker set search_path='' as $$
select jsonb_build_object('id',s.id,'group_id',s.group_id,'organization_id',s.organization_id,'title',s.title,'details',s.details,'tracking_reference',s.tracking_reference,'status',s.status,'revision',s.revision,'created_at',s.created_at,'updated_at',s.updated_at,'can_process',s.applicant_id<>auth.uid() and exists(select 1 from tw_core.groups g where g.id=s.group_id and g.owner_id=auth.uid()));
$$;
revoke all on function tw_core.project_case(tw_core.submissions) from public,anon;
grant execute on function tw_core.project_case(tw_core.submissions) to authenticated;
create function public.tw_list_submissions(p_mode text,p_org uuid default null) returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(tw_core.project_case(q.case_row) order by q.created_at desc),'[]'::jsonb) from
 (select s as case_row,s.created_at from tw_core.submissions s where (p_mode='mine' and s.applicant_id=auth.uid()) or (p_mode='received' and s.organization_id=p_org and exists(select 1 from tw_core.groups g where g.id=s.group_id and g.owner_id=auth.uid())) order by s.created_at desc limit 100) q
$$;
create function public.tw_get_submission(p_case uuid) returns jsonb language sql stable security invoker set search_path='' as $$select tw_core.project_case(s) from tw_core.submissions s where s.id=p_case$$;
create function public.tw_submit(p_group uuid,p_request uuid,p_title text,p_details text) returns jsonb language plpgsql security invoker set search_path='' as $$
declare r tw_core.submissions; org uuid;
begin
 select organization_id into org from tw_core.groups where id=p_group;
 if org is null then raise exception 'unavailable' using errcode='42501'; end if;
 select * into r from tw_core.submissions where group_id=p_group and applicant_id=auth.uid() and request_id=p_request;
 if found then
  if r.title<>btrim(p_title) or r.details<>btrim(p_details) then raise exception 'conflict' using errcode='23505'; end if;
  return tw_core.project_case(r);
 end if;
 insert into tw_core.submissions(group_id,organization_id,request_id,title,details) values(p_group,org,p_request,btrim(p_title),btrim(p_details)) returning * into r;
 insert into tw_core.case_events(submission_id,action) values(r.id,'submitted');
 return tw_core.project_case(r);
end;$$;
create function public.tw_case_action(p_case uuid,p_action text,p_revision integer,p_reason text default '') returns jsonb language plpgsql security invoker set search_path='' as $$
declare r tw_core.submissions; next_status text;
begin
 select * into r from tw_core.submissions s where s.id=p_case and s.applicant_id<>auth.uid() and exists(select 1 from tw_core.groups g where g.id=s.group_id and g.owner_id=auth.uid());
 if not found then raise exception 'unavailable' using errcode='42501'; end if;
 if r.revision<>p_revision then raise exception 'stale' using errcode='40001'; end if;
 next_status := case when p_action='start_review' and r.status='submitted' then 'in_review' when p_action='approve' and r.status='in_review' then 'approved' when p_action='reject' and r.status='in_review' then 'rejected' when p_action='complete' and r.status='approved' then 'completed' end;
 if next_status is null or length(coalesce(p_reason,''))>1000 or (p_action='reject' and length(btrim(coalesce(p_reason,'')))=0) then raise exception 'invalid transition' using errcode='22023'; end if;
 update tw_core.submissions set status=next_status,revision=revision+1,updated_at=now() where id=p_case and revision=p_revision returning * into r;
 if not found then raise exception 'stale' using errcode='40001'; end if;
 insert into tw_core.case_events(submission_id,action,reason) values(p_case,p_action,coalesce(p_reason,''));
 return tw_core.project_case(r);
end;$$;
create function public.tw_case_events(p_case uuid) returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'action',e.action,'created_at',e.created_at,'reason',e.reason) order by e.created_at),'[]'::jsonb)
 from tw_core.case_events e where e.submission_id=p_case
$$;
-- Explicit per-function grants; no implicit PUBLIC execution. Readiness exposes only a constant.
revoke all on function public.tw_online_version() from public, anon, authenticated;
grant execute on function public.tw_online_version() to anon, authenticated;
revoke all on function public.tw_list_organizations(), public.tw_create_organization(text), public.tw_list_groups(uuid), public.tw_create_group(uuid,text,text,boolean), public.tw_get_intake(uuid), public.tw_list_submissions(text,uuid), public.tw_get_submission(uuid), public.tw_submit(uuid,uuid,text,text), public.tw_case_action(uuid,text,integer,text), public.tw_case_events(uuid) from public,anon,authenticated;
grant execute on function public.tw_list_organizations(), public.tw_create_organization(text), public.tw_list_groups(uuid), public.tw_create_group(uuid,text,text,boolean), public.tw_get_intake(uuid), public.tw_list_submissions(text,uuid), public.tw_get_submission(uuid), public.tw_submit(uuid,uuid,text,text), public.tw_case_action(uuid,text,integer,text), public.tw_case_events(uuid) to authenticated;
commit;
