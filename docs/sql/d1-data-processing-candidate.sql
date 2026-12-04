-- D1 data processing production-review candidate, after D1 intake.
-- Apply once after baseline review; both gates remain disabled.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
do $$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled)
 then raise exception 'D1 intake gate must remain disabled';end if;
end $$;
alter table tw_identity.data_intake_gate add column processing_enabled boolean not null default false;
create table tw_identity.data_case_workflow(
 submission_id uuid primary key references tw_identity.data_submissions(id),
 state text not null check(state in ('in_review','approved','rejected','closed')),
 decision text check(decision in ('approved','rejected')),
 closed_at timestamptz,
 check((state='in_review' and decision is null and closed_at is null) or
 (state in ('approved','rejected') and decision is not null and decision=state and closed_at is null) or
 (state='closed' and decision is not null and closed_at is not null))
);
create table tw_identity.data_case_events(
 submission_id uuid not null references tw_identity.data_submissions(id),
 revision integer not null check(revision>0),actor_id uuid not null references tw_identity.principals(id),
 state text not null check(state in ('in_review','approved','rejected','closed')),
 reason text not null check(length(reason)<=1000),created_at timestamptz not null default now(),
 primary key(submission_id,revision)
);
create index data_events_actor on tw_identity.data_case_events(actor_id);
alter table tw_identity.data_case_workflow enable row level security;
alter table tw_identity.data_case_events enable row level security;
revoke all on tw_identity.data_case_workflow,tw_identity.data_case_events from public,anon,authenticated;

create function tw_identity.require_data_processing() returns void language plpgsql stable security definer set search_path='' as $$
begin
 perform tw_identity.require_data_intake();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and processing_enabled) then raise exception 'Processing unavailable' using errcode='42501';end if;
end $$;

create function tw_identity.data_intake_control(p_org uuid,p_group uuid) returns jsonb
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
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,'status',g->>'status','publishedVersion',v.version,
 'repeatPolicy',v.repeat_policy,'canOpen',g->>'status'='paused' and ready,'canPause',g->>'status'='active');
end $$;
create function tw_identity.data_set_intake(p_org uuid,p_group uuid,p_revision integer,p_command text,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); c jsonb;
begin
 perform tw_identity.require_data_processing();
 perform tw_identity.group_directory_lock(p_org,a);
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group for update;
 c:=tw_identity.data_intake_control(p_org,p_group);
 if p_revision is null or p_revision<>(c->>'revision')::integer then raise exception 'Revision conflict' using errcode='40001';end if;
 if p_confirm is distinct from true or p_command is null or p_command not in ('open','pause') then raise exception 'Invalid command' using errcode='22023';end if;
 if (p_command='open' and not (c->>'canOpen')::boolean) or (p_command='pause' and not (c->>'canPause')::boolean) then raise exception 'Intake transition unavailable' using errcode='42501';end if;
 update tw_identity.groups set status=case when p_command='open' then 'active' else 'paused' end,revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'data_intake_'||p_command,p_group,p_revision+1);
 return tw_identity.data_intake_control(p_org,p_group);
end $$;

-- Staff authorization always derives explicit group role. No org-owner bypass.
create function tw_identity.data_staff_role(p_org uuid,p_group uuid,p_actor uuid) returns text
language plpgsql stable security definer set search_path='' as $$
declare g jsonb;
begin
 g:=tw_identity.group_directory_summary(p_org,p_group,p_actor);
 return g->>'myRole';
end $$;
create function tw_identity.data_case_public_history(p_id uuid) returns jsonb
language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('state',state,'reason',reason,'createdAt',created_at) order by revision),'[]'::jsonb)
 from tw_identity.data_case_events where submission_id=p_id
$$;
create function tw_identity.data_case_state(p_id uuid) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('state',coalesce(w.state,'received'),'decision',w.decision,'closedAt',w.closed_at,'history',tw_identity.data_case_public_history(p_id))
 from (select 1) seed left join tw_identity.data_case_workflow w on w.submission_id=p_id
$$;
create function tw_identity.data_staff_list(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 perform tw_identity.require_data_processing();
 if not tw_identity.member_of(p_org,a) then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('items',coalesce((select jsonb_agg(jsonb_build_object('submissionId',q.id,'groupId',q.group_id,'organizationId',q.org_id,'groupName',q.name,'receiptId',q.receipt_id,'submittedAt',q.submitted_at,'state',q.state) order by q.submitted_at desc,q.id)
 from (select r.id,r.group_id,r.org_id,g.name,r.receipt_id,r.submitted_at,coalesce(w.state,'received') state
 from tw_identity.data_submissions r join tw_identity.groups g on g.org_id=r.org_id and g.id=r.group_id
 join tw_identity.group_grants x on x.org_id=r.org_id and x.group_id=r.group_id and x.principal_id=a
 left join tw_identity.data_case_workflow w on w.submission_id=r.id
 where r.org_id=p_org and r.status='submitted' and (x.preset='Owner')=(g.owner_id=a)
 order by r.submitted_at desc,r.id limit 100) q),'[]'::jsonb));
end $$;
create function tw_identity.data_staff_detail(p_org uuid,p_group uuid,p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); v_role text; r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; st jsonb; allowed text[]:='{}'; g tw_identity.groups%rowtype;
begin
 perform tw_identity.require_data_processing();
 v_role:=tw_identity.data_staff_role(p_org,p_group,a);
 select * into r from tw_identity.data_submissions where org_id=p_org and group_id=p_group and id=p_id and status='submitted';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into strict v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group and version=r.rule_version;
 select * into strict g from tw_identity.groups where org_id=p_org and id=p_group;
 st:=tw_identity.data_case_state(p_id);
 if g.status<>'archived' and r.applicant_id<>a then
  if st->>'state'='received' and v_role in ('Owner','Manager','Processor','Approver') then allowed:=array['start_review'];
  elsif st->>'state'='in_review' and v_role in ('Owner','Manager','Approver') then allowed:=array['approve','reject'];
  elsif st->>'state' in ('approved','rejected') and v_role in ('Owner','Manager','Approver') then allowed:=array['close'];end if;
 end if;
 return jsonb_build_object('submission',tw_identity.data_submission_projection(r),'groupName',g.name,'metadataFields',v.metadata_fields,'workflow',st,'allowedCommands',to_jsonb(allowed));
end $$;
create function tw_identity.data_staff_command(p_org uuid,p_group uuid,p_id uuid,p_revision integer,p_command text,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; d jsonb; next_state text; prior_decision text; reason text;
begin
 perform tw_identity.require_data_processing();
 perform tw_identity.group_directory_lock(p_org,a);
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group for update;
 select * into r from tw_identity.data_submissions where org_id=p_org and group_id=p_group and id=p_id and status='submitted' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 d:=tw_identity.data_staff_detail(p_org,p_group,p_id);
 if p_revision is null or p_revision<>r.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 if p_command is null or not ((d->'allowedCommands') ? p_command) then raise exception 'Access denied' using errcode='42501';end if;
 if p_reason is null or length(p_reason)>1000 or (p_command<>'start_review' and p_reason !~ '[^[:space:]]') then raise exception 'Reason required' using errcode='22023';end if;
 reason:=btrim(p_reason);
 next_state:=case p_command when 'start_review' then 'in_review' when 'approve' then 'approved' when 'reject' then 'rejected' else 'closed' end;
 prior_decision:=d->'workflow'->>'decision';
 insert into tw_identity.data_case_workflow(submission_id,state,decision,closed_at) values(p_id,next_state,case when next_state in ('approved','rejected') then next_state else prior_decision end,case when next_state='closed' then now() else null end)
 on conflict(submission_id) do update set state=excluded.state,decision=excluded.decision,closed_at=excluded.closed_at;
 update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=p_id;
 insert into tw_identity.data_case_events(submission_id,revision,actor_id,state,reason) values(p_id,r.revision+1,a,next_state,reason);
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'data_case_'||p_command,p_id);
 return tw_identity.data_staff_detail(p_org,p_group,p_id);
end $$;
create function tw_identity.data_my_history(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 perform tw_identity.require_data_processing();
 if not exists(select 1 from tw_identity.data_submissions where id=p_id and applicant_id=a and status='submitted') then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('submissionId',p_id,'workflow',tw_identity.data_case_state(p_id));
end $$;
-- A closed case permits repeat only when current policy is after_closure or concurrent.
create or replace function tw_identity.data_repeat_check(p_org uuid,p_group uuid,p_actor uuid,p_policy text) returns void
language plpgsql stable security definer set search_path='' as $$
begin
 if p_policy<>'concurrent' and exists(select 1 from tw_identity.data_submissions r left join tw_identity.data_case_workflow w on w.submission_id=r.id
 where r.org_id=p_org and r.group_id=p_group and r.applicant_id=p_actor and r.status='submitted' and (p_policy='no_repeat' or w.state is distinct from 'closed')) then
 raise exception 'Repeat not currently permitted' using errcode='40001';end if;
end $$;

revoke all on function tw_identity.require_data_processing(),tw_identity.data_intake_control(uuid,uuid),tw_identity.data_set_intake(uuid,uuid,integer,text,boolean),tw_identity.data_staff_role(uuid,uuid,uuid),tw_identity.data_case_public_history(uuid),tw_identity.data_case_state(uuid),tw_identity.data_staff_list(uuid),tw_identity.data_staff_detail(uuid,uuid,uuid),tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text),tw_identity.data_my_history(uuid) from public,anon,authenticated;
grant execute on function tw_identity.data_intake_control(uuid,uuid),tw_identity.data_set_intake(uuid,uuid,integer,text,boolean),tw_identity.data_staff_list(uuid),tw_identity.data_staff_detail(uuid,uuid,uuid),tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text),tw_identity.data_my_history(uuid) to authenticated;
create function public.tw_d1_intake_control(p_org uuid,p_group uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_intake_control(p_org,p_group)$$;
create function public.tw_d1_set_intake(p_org uuid,p_group uuid,p_revision integer,p_command text,p_confirm boolean) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_set_intake(p_org,p_group,p_revision,p_command,p_confirm)$$;
create function public.tw_d1_received(p_org uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_staff_list(p_org)$$;
create function public.tw_d1_staff_detail(p_org uuid,p_group uuid,p_id uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_staff_detail(p_org,p_group,p_id)$$;
create function public.tw_d1_staff_command(p_org uuid,p_group uuid,p_id uuid,p_revision integer,p_command text,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_staff_command(p_org,p_group,p_id,p_revision,p_command,p_reason)$$;
create function public.tw_d1_my_history(p_id uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_my_history(p_id)$$;
revoke all on function public.tw_d1_intake_control(uuid,uuid),public.tw_d1_set_intake(uuid,uuid,integer,text,boolean),public.tw_d1_received(uuid),public.tw_d1_staff_detail(uuid,uuid,uuid),public.tw_d1_staff_command(uuid,uuid,uuid,integer,text,text),public.tw_d1_my_history(uuid) from public,anon,authenticated;
grant execute on function public.tw_d1_intake_control(uuid,uuid),public.tw_d1_set_intake(uuid,uuid,integer,text,boolean),public.tw_d1_received(uuid),public.tw_d1_staff_detail(uuid,uuid,uuid),public.tw_d1_staff_command(uuid,uuid,uuid,integer,text,text),public.tw_d1_my_history(uuid) to authenticated;

-- Scope permissions to the processing objects and the replaced private helper.
revoke all on function tw_identity.data_repeat_check(uuid,uuid,uuid,text) from public,anon,authenticated;
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.data_case_workflow,tw_identity.data_case_events from service_role';
  execute 'revoke all on function tw_identity.require_data_processing(),tw_identity.data_intake_control(uuid,uuid),tw_identity.data_set_intake(uuid,uuid,integer,text,boolean),tw_identity.data_staff_role(uuid,uuid,uuid),tw_identity.data_case_public_history(uuid),tw_identity.data_case_state(uuid),tw_identity.data_staff_list(uuid),tw_identity.data_staff_detail(uuid,uuid,uuid),tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text),tw_identity.data_my_history(uuid) from service_role';
  execute 'revoke all on function public.tw_d1_intake_control(uuid,uuid),public.tw_d1_set_intake(uuid,uuid,integer,text,boolean),public.tw_d1_received(uuid),public.tw_d1_staff_detail(uuid,uuid,uuid),public.tw_d1_staff_command(uuid,uuid,uuid,integer,text,text),public.tw_d1_my_history(uuid) from service_role';
  execute 'revoke all on function tw_identity.data_repeat_check(uuid,uuid,uuid,text) from service_role';
 end if;
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where ((n.nspname='public' and p.proname in ('tw_d1_intake_control','tw_d1_set_intake','tw_d1_received','tw_d1_staff_detail','tw_d1_staff_command','tw_d1_my_history')) or (n.nspname='tw_identity' and p.proname in ('require_data_processing','data_intake_control','data_set_intake','data_staff_role','data_case_public_history','data_case_state','data_staff_list','data_staff_detail','data_staff_command','data_my_history','data_repeat_check'))) and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('data_case_workflow','data_case_events') and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D1 processing service role boundary failed';end if;
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('tw_d1_intake_control','tw_d1_set_intake','tw_d1_received','tw_d1_staff_detail','tw_d1_staff_command','tw_d1_my_history'))<>6
 or (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_data_processing','data_intake_control','data_set_intake','data_staff_role','data_case_public_history','data_case_state','data_staff_list','data_staff_detail','data_staff_command','data_my_history','data_repeat_check'))<>11
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('tw_d1_intake_control','tw_d1_set_intake','tw_d1_received','tw_d1_staff_detail','tw_d1_staff_command','tw_d1_my_history')
  and (p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or not has_function_privilege('authenticated',p.oid,'EXECUTE')))
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_data_processing','data_intake_control','data_set_intake','data_staff_role','data_case_public_history','data_case_state','data_staff_list','data_staff_detail','data_staff_command','data_my_history','data_repeat_check')
  and (p.prosecdef is distinct from (p.proname not in ('data_case_public_history','data_case_state')) or has_function_privilege('anon',p.oid,'EXECUTE')
   or has_function_privilege('authenticated',p.oid,'EXECUTE') is distinct from (p.proname in ('data_intake_control','data_set_intake','data_staff_list','data_staff_detail','data_staff_command','data_my_history'))))
 then raise exception 'D1 processing RPC boundary failed';end if;
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('data_case_workflow','data_case_events'))<>2
 or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r'
  and (not c.relrowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
 then raise exception 'D1 processing private table boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled)
 then raise exception 'D1 gates must remain disabled';end if;
end $$;
commit;
