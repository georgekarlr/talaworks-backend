-- Group workspace. Apply atomically after the stage activity and signed file releases.
set local lock_timeout='4s';
create table tw_identity.group_pool_v1(
 org_id uuid not null, group_id uuid not null, destination_id uuid primary key references tw_identity.attachment_destinations(id),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id));
create table tw_identity.live_revisions_v1(
 org_id uuid not null,group_id uuid not null,version int not null,first_version int not null,
 primary key(org_id,group_id,version),check(first_version between 1 and version),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id));
create table tw_identity.group_takeover_v1(
 org_id uuid not null,group_id uuid primary key,minutes integer not null check(minutes between 0 and 43200),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id));
create table tw_identity.group_assignments_v1(
 org_id uuid not null,group_id uuid not null,submission_id uuid primary key references tw_identity.data_submissions(id),
 handler uuid not null,assigned_at timestamptz not null default clock_timestamp(),sequence_no int not null,
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id));

create function pg_temp.tw_patch(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Review predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;
do $$
declare n text;
begin
 foreach n in array array['database_quota_scope_v1','account_database_quota_v1'] loop
  perform pg_temp.tw_patch(n,'''stage_visits_v1'',''case_messages_v1''','''group_takeover_v1'',''group_pool_v1'',''live_revisions_v1'',''group_assignments_v1'',''stage_visits_v1'',''case_messages_v1''');
 end loop;
 foreach n in array array['group_takeover_v1','group_pool_v1','live_revisions_v1','group_assignments_v1'] loop
  execute format('alter table tw_identity.%I enable row level security',n);
  execute format('revoke all on tw_identity.%I from public,anon,authenticated,service_role',n);
  execute format('create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.%I for each row execute function tw_identity.account_database_quota_v1()',n);
  execute format('create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.%I for each statement execute function tw_identity.deny_unmetered_database_truncate_v1()',n);
 end loop;
end $$;

-- A shared destination holds only its committed and pending bytes (one byte minimum
-- for the existing destination constraint). Fixed groups and private files retain priority.
create function tw_identity.pool_remaining_v1(o uuid) returns numeric language sql stable security definer set search_path='' as $$
 select tw_billing_private.paid_managed_bytes_v3(o,q.additional_gb)
 - (select coalesce(sum(quota_bytes),0) from tw_identity.attachment_destinations where org_id=o and mode='talaworks_managed')
 - (select coalesce(sum(bytes),0) from tw_attachment_http_private.owner_files_v1 where org_id=o and state<>'removed')
 from tw_identity.organization_database_quota_v1 q where q.org_id=o and q.enforcement_enabled and q.policy_mode='files'
$$;
create function tw_identity.size_group_v1(dst uuid,amount bigint) returns void language plpgsql security definer set search_path='' as $$
declare d tw_identity.attachment_destinations%rowtype; available numeric;
begin
 select * into strict d from tw_identity.attachment_destinations where id=dst and mode='talaworks_managed' for update;
 perform 1 from tw_identity.organization_database_quota_v1 where org_id=d.org_id for update;
 available:=tw_identity.pool_remaining_v1(d.org_id);
 if amount is null or amount<1 or amount<tw_identity.destination_charged_bytes(dst) or
   (amount>d.quota_bytes and (available is null or amount-d.quota_bytes>available))
 then raise exception 'Insufficient storage' using errcode='23514';end if;
 if amount<>d.quota_bytes then
  update tw_identity.attachment_destinations set quota_bytes=amount where id=dst;
  update tw_identity.storage_destination_budget_v2 set max_held_bytes=least(amount,
    (select max_held_bytes from tw_identity.storage_attempt_budget_v2 where singleton)) where destination_id=dst;
  if not found then raise exception 'Storage budget missing' using errcode='23514';end if;
 end if;
end $$;
create function tw_identity.admit_pool_v1(dst uuid,additional bigint) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from tw_identity.group_pool_v1 where destination_id=dst) then return false;end if;
 perform tw_identity.size_group_v1(dst,tw_identity.destination_charged_bytes(dst)::bigint+additional);
 return true;
end $$;
create function tw_identity.return_pool_v1() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select from tw_identity.group_pool_v1 where destination_id=new.destination_id) then
  perform 1 from tw_identity.attachment_destinations where id=new.destination_id for update;
  perform tw_identity.size_group_v1(new.destination_id,greatest(1,tw_identity.destination_charged_bytes(new.destination_id)::bigint));
 end if;
 return null;
end $$;
create trigger return_pool_v1 after update of released_at on tw_identity.attachment_reservations
 for each row when(old.released_at is null and new.released_at is not null) execute function tw_identity.return_pool_v1();
create trigger return_pool_v1 after update of released_at on tw_identity.approval_output_reservations
 for each row when(old.released_at is null and new.released_at is not null) execute function tw_identity.return_pool_v1();
select pg_temp.tw_patch('reserve_attachment','if used+p_bytes>dst.quota_bytes then',
 'if used+p_bytes>dst.quota_bytes and not tw_identity.admit_pool_v1(dst.id,p_bytes) then');
select pg_temp.tw_patch('reserve_output_attachment','or tw_identity.destination_charged_bytes(dst.id)+p_bytes>dst.quota_bytes then',
 'or (tw_identity.destination_charged_bytes(dst.id)+p_bytes>dst.quota_bytes and not tw_identity.admit_pool_v1(dst.id,p_bytes)) then');

-- Existing applications can resume across explicitly compatible publications only.
create function tw_identity.live_version_v1(o uuid,g uuid,v integer) returns boolean language sql stable security definer set search_path='' as $$
 select v between coalesce(l.first_version,x.version) and x.version from
 (select max(version) as version from tw_identity.intake_rule_versions where org_id=o and group_id=g) x
 left join tw_identity.live_revisions_v1 l on l.org_id=o and l.group_id=g and l.version=x.version
$$;
do $edit$
declare n text;frag text:='(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)';
begin
 perform pg_temp.tw_patch('form_design_command_v1',$a$summary->>'status' is distinct from 'paused'$a$,
  $a$coalesce(summary->>'status','') not in ('paused','active')$a$);
 perform pg_temp.tw_patch('flow_command_v1','select max(version) into current_version from tw_identity.intake_rule_versions where org_id=o and group_id=g;',
 'current_version:=case when tw_identity.live_version_v1(o,g,r.rule_version) then r.rule_version else -1 end;');
 foreach n in array array['file_draft_command','data_draft_command'] loop
  perform pg_temp.tw_patch(n,'if r.rule_version<>v.version then',
  'if r.rule_version<>v.version and tw_identity.live_version_v1(org,grp,r.rule_version) then
    select * into strict v from tw_identity.intake_rule_versions where org_id=org and group_id=grp and version=r.rule_version;
   end if;
   if r.rule_version<>v.version then');
 end loop;
 foreach n in array array['my_attachment_readiness','my_attachment_status'] loop
  perform pg_temp.tw_patch(n,'r.rule_version='||frag,'tw_identity.live_version_v1(r.org_id,r.group_id,r.rule_version)');
 end loop;
 foreach n in array array['attachment_transfer_context','require_committed_file_slots'] loop
  perform pg_temp.tw_patch(n,'r.rule_version<>'||frag,'not tw_identity.live_version_v1(r.org_id,r.group_id,r.rule_version)');
 end loop;
 perform pg_temp.tw_patch('reserve_attachment','draft.rule_version<>(select max(version) from tw_identity.intake_rule_versions where org_id=org and group_id=grp)',
 'not tw_identity.live_version_v1(org,grp,draft.rule_version)');
 perform pg_temp.tw_patch('case_activity_v1','and not exists(select 1 from tw_identity.intake_rule_versions where org_id=o and group_id=g and version>r.rule_version);',
 'and tw_identity.live_version_v1(o,g,r.rule_version);');
 perform pg_temp.tw_patch('case_activity_v1','not exists(select 1 from tw_identity.intake_rule_versions where org_id=o and group_id=g and version>r.rule_version)',
 'tw_identity.live_version_v1(o,g,r.rule_version)');
 perform pg_temp.tw_patch('case_activity_v1','else rules:=tw_identity.data_rule_for_applicant(o,g);end if;',
 'else rules:=tw_identity.data_rule_for_applicant(o,g);
    if tw_identity.live_version_v1(o,g,r.rule_version) then
     select * into strict rules from tw_identity.intake_rule_versions where org_id=o and group_id=g and version=r.rule_version;
    end if;
   end if;');
end $edit$;

create function tw_identity.unfinished_group_v1(o uuid,g uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.data_submissions s left join tw_identity.data_case_workflow w on w.submission_id=s.id
 where s.org_id=o and s.group_id=g and tw_identity.live_version_v1(o,g,s.rule_version) and
 (s.status='draft' or (s.status='submitted' and s.interactive_state->>'nextForm' is not null
  and w.decision is distinct from 'rejected' and not exists(select 1 from tw_identity.stage_visits_v1 where source_id=s.id))))
$$;

create function tw_identity.protect_group_v1() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='group_attachment_plans' then
  if (new.mode,new.destination_id,new.slots) is not distinct from (old.mode,old.destination_id,old.slots) then return new;end if;
 elsif new.version=1 or exists(select from tw_identity.live_revisions_v1 x where x.org_id=new.org_id and x.group_id=new.group_id and x.version=new.version) then
  return new;
 end if;
 if tw_identity.unfinished_group_v1(new.org_id,new.group_id) then raise exception 'Finish current applications before replacing rules' using errcode='40001';end if;
 return new;
end $$;
create trigger protect_group_v1 before insert on tw_identity.intake_rule_versions for each row execute function tw_identity.protect_group_v1();
create trigger protect_group_v1 before update on tw_identity.group_attachment_plans for each row execute function tw_identity.protect_group_v1();

-- One locked transaction. Published policies are immutable, old forms keep
-- their answers, staff rules, receipts and output slots. Reuse existing validators.
create function tw_identity.publish_live_v1(o uuid,g uuid,rev int,b jsonb) returns integer
 language plpgsql security definer set search_path='' as $$
declare
 live tw_identity.intake_rule_versions%rowtype; design tw_identity.form_design_v1%rowtype;
 plan tw_identity.group_attachment_plans%rowtype; next_slots jsonb; compatible boolean;
 previous_first int; config jsonb; same_access boolean; same_policy boolean; u jsonb;
begin
 select * into strict live from tw_identity.intake_rule_versions where org_id=o and group_id=g order by version desc limit 1;
 select * into strict design from tw_identity.form_design_v1 where org_id=o and group_id=g for update;
 if design.revision is distinct from (b->>'design')::int or live.version is distinct from (b->>'version')::int
  or live.interactive_definition is null or (b->>'repeat') is null
  or jsonb_typeof(b->'instructions') is distinct from 'string'
  or jsonb_typeof(b->'policy') is distinct from 'object'
  or jsonb_typeof(b->'ids') is distinct from 'array' or b->>'audience' is null
  or (b->>'audience'='allowlist' and jsonb_array_length(b->'ids')=0)
 then raise exception 'Review publication' using errcode='40001';end if;
 select * into plan from tw_identity.group_attachment_plans where org_id=o and group_id=g;
 select coalesce(jsonb_agg((q->'slot')||'{"minFiles":0}'::jsonb order by i,j),'[]') into next_slots
 from jsonb_array_elements(design.definition->'forms') with ordinality x(f,i)
 cross join lateral jsonb_array_elements(f->'items') with ordinality y(q,j) where q ? 'slot';
 if (next_slots<>'[]' and (plan.mode is distinct from 'talaworks_managed' or plan.destination_id is null))
   or (next_slots='[]' and coalesce(plan.mode,'none')<>'none')
   or (plan.destination_id is not null and not tw_identity.destination_accepts_new_files(plan.destination_id))
 then raise exception 'Check document storage before changing modes' using errcode='23514';end if;
 config:=tw_identity.group_intake_detail(o,g);
 same_access:=config->>'eligibilityMode'=b->>'audience' and (config->'applicantPrincipalIds') @> (b->'ids') and (b->'ids') @> (config->'applicantPrincipalIds');
 u:=jsonb_build_object('organizationId',o,'groupId',g,'action','read');
 same_policy:=(tw_identity.intake_policy_command_v1(u)->'policy')=b->'policy';
 compatible:=coalesce(plan.slots,'[]')=next_slots and same_access and same_policy and live.repeat_policy=b->>'repeat';
 if not compatible and tw_identity.unfinished_group_v1(o,g) then
  raise exception 'Finish open applications before changing documents, repeat rules or access' using errcode='40001';
 end if;
 select first_version into previous_first from tw_identity.live_revisions_v1 where org_id=o and group_id=g and version=live.version;
 -- The transient paused state is invisible to other sessions. Any error rolls back the entire change.
 update tw_identity.groups set status='paused' where org_id=o and id=g and status='active';
 if not found then raise exception 'Intake changed' using errcode='40001';end if;
 if not same_policy then
  perform tw_identity.intake_policy_command_v1(u||jsonb_build_object('action','save','expectedRevision',rev,'policy',b->'policy'));rev:=rev+1;
 end if;
 if not same_access then
  perform tw_identity.group_intake_command(o,g,rev,'update_eligibility',
    jsonb_build_object('mode',b->>'audience','applicantPrincipalIds',b->'ids','confirmScopeChange',true));rev:=rev+1;
 end if;
 perform tw_identity.group_intake_command(o,g,rev,'update_intake',jsonb_build_object('instructions',b->'instructions',
  'metadataFields',jsonb_build_array(jsonb_build_object('id','68a36f58-301a-4aed-a709-1b85ab82dd30','label','Interactive application · v'||design.revision,'type','long_text','required',true))));
 rev:=rev+1;
 if next_slots<>coalesce(plan.slots,'[]') then
  perform tw_identity.attachment_plan_save(o,g,rev,jsonb_build_object('mode',plan.mode,'destinationId',plan.destination_id,'slots',next_slots,'confirm',true));rev:=rev+1;
 end if;
 insert into tw_identity.live_revisions_v1 values(o,g,live.version+1,
   case when compatible then coalesce(previous_first,live.version) else live.version+1 end);
 perform tw_identity.publish_data_rules(o,g,rev,b->>'repeat');rev:=rev+1;
 if next_slots<>'[]' then perform tw_identity.publish_attachment_rules(o,g,rev,true);rev:=rev+1;end if;
 update tw_identity.groups set status='active',revision=rev+1 where org_id=o and id=g and revision=rev;
 if not found then raise exception 'Refresh group' using errcode='40001';end if;
 return rev+1;
end $$;

-- Only an actual takeover changes the handler. Activity by the handler resets the clock.
create function tw_identity.takeover_ready_v1(sid uuid,elapsed int) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(elapsed>0 and greatest(j.assigned_at,
   (select max(created_at) from tw_identity.data_case_events where submission_id=sid and actor_id=j.handler),
   (select max(sent_at) from tw_identity.case_messages_v1 where submission_id=sid and author_id=j.handler))
   <=statement_timestamp()-make_interval(mins=>elapsed),false) from tw_identity.group_assignments_v1 j where j.submission_id=sid
$$;
create function tw_identity.group_dashboard_v1(p_input jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 o uuid:=(p_input->>'organizationId')::uuid; g uuid:=(p_input->>'groupId')::uuid; a uuid:=tw_identity.actor();
 cmd text:=p_input->>'action'; info jsonb; manager boolean; role_name text; rev int; result jsonb;
 destination tw_identity.attachment_destinations%rowtype; amount bigint;
 target uuid; s tw_identity.data_submissions%rowtype; job tw_identity.group_assignments_v1%rowtype;
 ver int; delay_minutes int; selected int; page_number int:=coalesce((p_input->>'page')::int,0); event_name text;
begin
 perform tw_identity.require_data_processing();
 if g is null or o is null or a is null or coalesce(cmd,'') not in ('read','assign','storage','publish','takeover')
 or octet_length(p_input::text)>24000 or page_number not between 0 and 100000
 then raise exception 'Invalid request' using errcode='22023';end if;
 if cmd<>'read' then
  if p_input->'confirm' is distinct from 'true'::jsonb or not exists(select from tw_billing_private.annual_term_v1(o))
    then raise exception 'Confirmation required' using errcode='42501';end if;
  perform tw_identity.group_directory_lock(o,a);
  perform 1 from tw_identity.groups where org_id=o and id=g for update;
 end if;
 info:=tw_identity.group_directory_summary(o,g,a);
 role_name:=info->>'myRole'; manager:=role_name in ('Owner','Manager');rev:=(info->>'revision')::int;
 if rev is distinct from (p_input->>'groupRevision')::int or info->>'status'='archived'
 then raise exception 'Refresh group' using errcode='40001';end if;
 if cmd in ('publish','storage') and role_name is distinct from 'Owner' then raise exception 'Owner required' using errcode='42501';end if;
 select coalesce((select minutes from tw_identity.group_takeover_v1 where group_id=g and org_id=o),0) into delay_minutes;
 if cmd='takeover' then
  if not manager or coalesce(p_input->>'minutes','') !~ '^[0-9]{1,5}$' then raise exception 'Invalid setting' using errcode='42501'; end if;
  insert into tw_identity.group_takeover_v1 values(o,g,(p_input->>'minutes')::int)
    on conflict(group_id) do update set minutes=excluded.minutes;
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,target_id,event,group_revision) values(a,o,g,'group_takeover_updated',rev);
 elsif cmd='assign' then
  select * into strict s from tw_identity.data_submissions where org_id=o and group_id=g and id=(p_input->>'submissionId')::uuid and status='submitted' for update;
  select * into job from tw_identity.group_assignments_v1 where submission_id=s.id;
  target:=(p_input->>'handler')::uuid;
  if (p_input->>'sequence')::int is distinct from coalesce(job.sequence_no,0)
     or (tw_identity.data_case_state(s.id)->>'state') not in ('received','in_review')
     then raise exception 'Refresh task' using errcode='40001';end if;
  if role_name not in ('Owner','Manager','Processor','Approver') or s.applicant_id in (a,target) or target is null
   or (not manager and job.handler is distinct from a and not (target=a and (job.handler is null or tw_identity.takeover_ready_v1(s.id,delay_minutes) is true)))
   or tw_identity.data_staff_role(o,g,target) not in ('Owner','Manager','Processor','Approver')
   then raise exception 'Assignment unavailable' using errcode='42501';end if;
  insert into tw_identity.group_assignments_v1 values(o,g,s.id,target,clock_timestamp(),1)
   on conflict(submission_id) do update set handler=target,assigned_at=clock_timestamp(),sequence_no=job.sequence_no+1;
  insert into tw_identity.audit(actor_id,org_id,target_id,subject_principal_id,event,group_revision)
   values(a,o,s.id,target,'group_case_assigned',rev);
 elsif cmd='storage' then
  select * into strict destination from tw_identity.attachment_destinations where org_id=o and group_id=g
    and mode='talaworks_managed' and enabled and verified_at is not null for update;
  if not exists(select 1 from tw_identity.organizations where id=o and owner_id=a) then raise exception 'Organization owner required' using errcode='42501';end if;
  if p_input->>'mode'='shared' then
   amount:=greatest(1,tw_identity.destination_charged_bytes(destination.id)::bigint);
   insert into tw_identity.group_pool_v1 values(o,g,destination.id) on conflict do nothing;
   event_name:='group_storage_shared';
  elsif p_input->>'mode'='fixed' and p_input->>'amount' ~ '^[1-9][0-9]{0,9}$' then
   amount:=(p_input->>'amount')::bigint*1000000;
   delete from tw_identity.group_pool_v1 where destination_id=destination.id;
   event_name:='group_storage_fixed';
  else raise exception 'Invalid storage' using errcode='22023';end if;
  perform tw_identity.size_group_v1(destination.id,amount);
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,target_id,event,group_revision) values(a,o,g,event_name,rev);
 elsif cmd='publish' then
  rev:=tw_identity.publish_live_v1(o,g,rev,p_input);
 end if;
 result:=jsonb_build_object('organizationId',o,'groupId',g,'revision',rev,'action',cmd);
 if cmd<>'read' then return result;end if;
 select max(version) into ver from tw_identity.intake_rule_versions where org_id=o and group_id=g;
 selected:=coalesce((p_input->>'version')::int,ver);
 result:=result||jsonb_build_object('version',ver,'page',page_number,'minutes',delay_minutes,
  'counts',(select jsonb_build_object('submitted',count(*),'waiting',count(*) filter(where w.state is null or w.state='received'),
    'review',count(*) filter(where w.state='in_review'),'closed',count(*) filter(where w.state='closed'))
   from tw_identity.data_submissions d left join tw_identity.data_case_workflow w on w.submission_id=d.id
   where d.group_id=g and d.org_id=o and d.status='submitted'),
  'cases',coalesce((select jsonb_agg(jsonb_build_object('id',v.id,'receipt',v.receipt_id,'version',v.rule_version,'time',v.submitted_at,
    'state',coalesce(w.state,'received'),'handler',j.handler,'sequence',coalesce(j.sequence_no,0),'mine',v.applicant_id=a,'takeover',coalesce(tw_identity.takeover_ready_v1(v.id,delay_minutes),false))
    order by v.submitted_at desc,v.id)
   from (select * from tw_identity.data_submissions where group_id=g and org_id=o and status='submitted'
    order by submitted_at desc,id limit 20 offset page_number*20) v
   left join tw_identity.data_case_workflow w on w.submission_id=v.id
   left join tw_identity.group_assignments_v1 j on j.submission_id=v.id),'[]'));
 if not manager then return result;end if;
 select * into destination from tw_identity.attachment_destinations where org_id=o and group_id=g and mode='talaworks_managed' and enabled and verified_at is not null limit 1;
 return result||jsonb_build_object('pending',tw_identity.unfinished_group_v1(o,g),
  'storage',case when destination.id is not null then jsonb_build_object('shared',exists(select 1 from tw_identity.group_pool_v1 where destination_id=destination.id),
   'assigned',destination.quota_bytes::text,'used',tw_identity.destination_charged_bytes(destination.id)::text,
   'available',greatest(0,tw_identity.pool_remaining_v1(o))::text,'canEdit',role_name='Owner' and exists(select from tw_identity.organizations where id=o and owner_id=a)) end,
  'published',(select jsonb_build_object('number',v.version,'time',v.published_at,'instructions',v.instructions,'repeat',v.repeat_policy,
     'definition',v.interactive_definition,'fields',case when v.interactive_definition is null then v.metadata_fields else '[]'::jsonb end)
   from tw_identity.intake_rule_versions v where org_id=o and group_id=g and version=selected),
  'draft',(select revision from tw_identity.form_design_v1 where group_id=g and org_id=o),
  'audience',(select jsonb_build_object('mode',eligibility_mode,'count',(select count(*) from tw_identity.group_applicants where org_id=o and group_id=g)) from tw_identity.group_intake_settings where group_id=g and org_id=o),
  'events',coalesce((select jsonb_agg(jsonb_build_object('name',e.event,'time',e.created_at,'actor',e.actor_id,'subject',e.subject_principal_id,'target',e.target_id) order by e.created_at desc)
    from (select x.* from tw_identity.audit x where x.org_id=o and (x.target_id=g or (x.event='group_case_assigned' and exists(select 1 from tw_identity.data_submissions d where d.id=x.target_id and d.group_id=g and d.org_id=o)))
    order by x.created_at desc limit 30) e),'[]'));
end $$;
create function public.tw_group_dashboard_v1(p_input jsonb) returns jsonb language sql set search_path='' as $$
 select tw_identity.group_dashboard_v1(p_input)
$$;
revoke all on function tw_identity.takeover_ready_v1(uuid,int),tw_identity.pool_remaining_v1(uuid),tw_identity.size_group_v1(uuid,bigint),tw_identity.admit_pool_v1(uuid,bigint),
 tw_identity.return_pool_v1(),tw_identity.live_version_v1(uuid,uuid,int),tw_identity.unfinished_group_v1(uuid,uuid),
 tw_identity.protect_group_v1(),tw_identity.publish_live_v1(uuid,uuid,int,jsonb),tw_identity.group_dashboard_v1(jsonb),public.tw_group_dashboard_v1(jsonb)
 from public,anon,authenticated,service_role;
grant execute on function public.tw_group_dashboard_v1(jsonb),tw_identity.group_dashboard_v1(jsonb) to authenticated;
notify pgrst,'reload schema';
