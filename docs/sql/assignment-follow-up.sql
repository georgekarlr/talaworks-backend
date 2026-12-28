-- After stage-assignees, stage-routing and action-center-workspaces.
set local lock_timeout='4s';

-- Start review already holds the group and receipt locks and checks decision rights.
-- Record the claim in the same transaction, preserving an existing handler or cover.
create function tw_identity.claim_on_review_v1() returns trigger
 language plpgsql set search_path='' as $$
declare s tw_identity.data_submissions; rev int;
begin
 select * into strict s from tw_identity.data_submissions where id=new.submission_id and status='submitted';
 if exists(select from tw_identity.group_assignments_v1 where submission_id=s.id) then return null;end if;
 if new.actor_id is distinct from tw_identity.actor() or new.actor_id=s.applicant_id
  or tw_identity.routing_member_v1(s.org_id,s.group_id,new.actor_id) is not true
  or tw_identity.stage_access_v1(s,new.actor_id) is distinct from 2
  or exists(select from tw_identity.data_submissions where replaces_id=s.id and status='submitted')
  then raise exception 'Review assignment unavailable' using errcode='42501';end if;
 select revision into strict rev from tw_identity.groups where org_id=s.org_id and id=s.group_id;
 insert into tw_identity.group_assignments_v1 values(s.org_id,s.group_id,s.id,new.actor_id,clock_timestamp(),1);
 insert into tw_identity.task_history_v1(org_id,group_id,submission_id,sequence_no,actor_id,handler,reason)
 values(s.org_id,s.group_id,s.id,1,new.actor_id,new.actor_id,'Assigned when review started');
 insert into tw_identity.audit(actor_id,org_id,target_id,subject_principal_id,event,group_revision)
 values(new.actor_id,s.org_id,s.id,new.actor_id,'group_case_assigned',rev);
 return null;
end $$;
create trigger claim_on_review_v1 after insert on tw_identity.data_case_events
 for each row when(new.state='in_review') execute function tw_identity.claim_on_review_v1();

-- Current conditions on this receipt, not a guess at the historical reason.
create function tw_identity.assignment_reason_v1(s tw_identity.data_submissions,reviewing boolean,counts jsonb)
 returns text language plpgsql stable set search_path='' as $$
declare pool jsonb;available int;present int;free int;
begin
 if tw_identity.awaiting_update_v1(s) then return 'Waiting for an updated form';end if;
 if coalesce(s.interactive_state ? 'request',false) then return 'Waiting for corrections';end if;
 select tw_identity.stage_pool_v1(s,r.roster) into pool from tw_identity.group_routing_v1 r
  where r.org_id=s.org_id and r.group_id=s.group_id and r.enabled;
 if pool is null then return 'Auto-assignment is off';end if;
 if jsonb_array_length(pool)=0 then return 'No staff in the stage pool';end if;
 with eligible as (
  select x.id,coalesce((counts->>x.id::text)::int,0)<x.capacity has_room,
   not exists(select from tw_identity.staff_cover_v1 d where d.org_id=s.org_id and d.group_id=s.group_id
    and d.staff=x.id and tw_identity.work_date_v1() between d.starts and d.ends) here
  from jsonb_to_recordset(pool) x(id uuid,capacity int)
  where x.id<>s.applicant_id and tw_identity.routing_member_v1(s.org_id,s.group_id,x.id)
   and tw_identity.stage_access_v1(s,x.id)=2 and tw_identity.decision_permitted_v1(s,x.id,'start_review')
 )
 select count(*),count(*) filter(where here),count(*) filter(where here and has_room)
 into available,present,free from eligible;
 return case when available=0 then 'No eligible reviewer in the stage pool'
  when present=0 then 'All eligible staff are away'
  when free=0 then 'Available staff are at capacity'
  when reviewing then 'Review started without a handler'
  else 'Eligible staff now available' end;
end $$;

-- Preview only accessible, unassigned work. Preserve the reviewer on older cases.
create function tw_identity.pending_plan_v1(o uuid,g uuid,a uuid)
 returns jsonb language plpgsql stable set search_path='' as $$
declare roster_data jsonb;counts jsonb;item record;recipient uuid;changes jsonb:='[]';pool jsonb;
begin
 select roster into roster_data from tw_identity.group_routing_v1 where org_id=o and group_id=g and enabled;
 if roster_data is null then return changes;end if;
 counts:=tw_identity.routing_load_v1(o,g);
 for item in
  select s as rec,w.state,(select e.actor_id from tw_identity.data_case_events e
   where e.submission_id=s.id and e.state='in_review' order by e.revision desc limit 1) reviewer
  from tw_identity.data_submissions s left join tw_identity.data_case_workflow w on w.submission_id=s.id
  where s.org_id=o and s.group_id=g and s.status='submitted' and coalesce(w.state,'received') in ('received','in_review')
   and s.applicant_id<>a and tw_identity.stage_access_v1(s,a)=2
   and not exists(select from tw_identity.group_assignments_v1 j where j.submission_id=s.id)
   and not tw_identity.awaiting_update_v1(s) and not coalesce(s.interactive_state ? 'request',false)
   and not exists(select from tw_identity.data_submissions u where u.replaces_id=s.id and u.status='submitted')
  order by s.submitted_at,s.id
 loop
  pool:=roster_data;
  if item.state='in_review' then
   select jsonb_agg(x) into pool from jsonb_array_elements(roster_data) x where x->>'id'=item.reviewer::text;
   if pool is null then continue;end if;
  end if;
  recipient:=tw_identity.route_to_v1(item.rec,pool,counts,null);
  if recipient is null then continue;end if;
  changes:=changes||jsonb_build_array(jsonb_build_object('id',(item.rec).id,'receipt',(item.rec).receipt_id,
   'revision',(item.rec).revision,'sequence',0,'from',null,'to',recipient));
  counts:=counts||jsonb_build_object(recipient::text,coalesce((counts->>recipient::text)::int,0)+1);
  exit when jsonb_array_length(changes)>=20;
 end loop;
 return changes;
end $$;

create function tw_identity.assign_pending_v1(o uuid,g uuid,a uuid,expected jsonb)
 returns void language plpgsql set search_path='' as $$
declare item jsonb;
begin
 if jsonb_typeof(expected) is distinct from 'array' or jsonb_array_length(expected) not between 1 and 20
  then raise exception 'Review pending assignments' using errcode='22023';end if;
 if tw_identity.pending_plan_v1(o,g,a) is distinct from expected then raise exception 'Refresh assignments' using errcode='40001';end if;
 perform 1 from tw_identity.data_submissions s where s.org_id=o and s.group_id=g and s.id in
  (select (x->>'id')::uuid from jsonb_array_elements(expected) x) order by s.id for update;
 if tw_identity.pending_plan_v1(o,g,a) is distinct from expected then raise exception 'Refresh assignments' using errcode='40001';end if;
 for item in select jsonb_array_elements(expected) loop
  perform tw_identity.route_write_v1(o,g,(item->>'id')::uuid,null,0,(item->>'to')::uuid,a,'balance');
 end loop;
end $$;
revoke all on function tw_identity.claim_on_review_v1(),
 tw_identity.assignment_reason_v1(tw_identity.data_submissions,boolean,jsonb),
 tw_identity.pending_plan_v1(uuid,uuid,uuid),tw_identity.assign_pending_v1(uuid,uuid,uuid,jsonb)
 from public,anon,authenticated,service_role;

create function pg_temp.followup_patch(n regprocedure,needle text,replacement text) returns void language plpgsql as $$
declare original text:=pg_get_functiondef(n);
begin
 if array_length(string_to_array(original,needle),1) is distinct from 2 then raise exception 'Unexpected assignment dependency %',n;end if;
 execute replace(original,needle,replacement);
end $$;
select pg_temp.followup_patch('tw_identity.queue_page_v1(uuid,uuid,uuid,jsonb,jsonb)',
 $a$'lane',x.lane,'state',x.state$a$,
 $b$'assignmentReason',case when x.pending and x.handler is null and not x.read_only then
    (select tw_identity.assignment_reason_v1(sub,x.state='in_review',(select tw_identity.routing_load_v1(o,g))) from tw_identity.data_submissions sub where sub.id=x.id) end,
   'lane',x.lane,'state',x.state$b$);
select pg_temp.followup_patch('tw_identity.queue_page_v1(uuid,uuid,uuid,jsonb,jsonb)',
 $a$'preview',case when p->'balance'='true'$a$,
 $b$'pendingPreview',case when p->'pendingOnly'='true' then tw_identity.pending_plan_v1(o,g,a) end,
   'preview',case when p->'balance'='true'$b$);
select pg_temp.followup_patch('tw_identity.group_dashboard_v1(jsonb)',
 $a$perform tw_identity.apply_balance_v1(o,g,a,p_input->'moves');$a$,
 $b$if p_input->'pendingOnly'='true' then
    perform tw_identity.assign_pending_v1(o,g,a,p_input->'moves');
   else
    perform tw_identity.apply_balance_v1(o,g,a,p_input->'moves');
   end if;$b$);

-- A live assignment task for managers. It expires on assignment or loss of access.
-- Keep only one action per receipt, and leave delivery to the in-app Action Center.
select pg_temp.followup_patch('tw_identity.notice_feed_v1(uuid)',
 $a$select c.assigned_at,'assignments'$a$,
 $b$select c.submitted_at,'assignments','unassigned','pending','assign',null
    where c.responsible and c.preset in ('Owner','Manager') and c.handler is null
     and c.state in ('received','in_review') and not c.replaced and not c.updating
     and not coalesce(c.progress ? 'request',false)
     and exists(select from tw_identity.group_routing_v1 p where p.org_id=c.org_id and p.group_id=c.group_id and p.enabled)
   union all
   select c.assigned_at,'assignments'$b$);
select pg_temp.followup_patch('tw_identity.notice_emailable_v1(uuid)',
 $a$where enabled.since is not null$a$,$b$where f.kind<>'unassigned' and enabled.since is not null$b$);

-- Older clients have a closed notice vocabulary. Opt in only in a staff workspace.
select pg_temp.followup_patch('public.tw_action_center_v1(jsonb)',
 $a$and (p_input->'audience')-'organizationId'='{"role":"staff"}'::jsonb$a$,
 $b$and (p_input->'audience')-'organizationId' in ('{"role":"staff"}'::jsonb,'{"role":"staff","assignmentAlerts":true}'::jsonb)$b$);
select pg_temp.followup_patch('public.tw_action_center_v1(jsonb)',
 $a$where (workspace_key is null or (f.audience=audience_key$a$,
 $b$where (f.kind<>'unassigned' or (audience_key='staff' and p_input#>'{audience,assignmentAlerts}'='true'::jsonb))
   and (workspace_key is null or (f.audience=audience_key$b$);

-- Keep the original review action on legacy clients. On a new client only the
-- assignment alert is actionable while the receipt needs a handler.
select pg_temp.followup_patch('public.tw_action_center_v1(jsonb)',
 $a$select f.*,seen.notice_id is null as unseen$a$,
 $b$select f.key_id,f.occurred,f.audience,f.category,f.kind,
   case when f.todo in ('start','review') and bool_or(f.kind='unassigned') over (partition by f.sid)
     then null else f.todo end as todo,
   f.org,f.grp,f.sid,f.group_name,f.stage,f.receipt_ref,f.deadline,seen.notice_id is null as unseen$b$);
