-- Reproduce competing processors in disposable relations only. Use after
-- receipt-write-conflicts.sql, or in its uncommitted verification transaction.
begin;
set local statement_timeout='10s';
create temp table fixture on commit drop as select gen_random_uuid() org,gen_random_uuid() grp,gen_random_uuid() sid,
 gen_random_uuid() first_actor,gen_random_uuid() second_actor,gen_random_uuid() applicant,null::uuid actor,2 access_level;
update fixture set actor=first_actor;
create temp table groups on commit drop as select org org_id,grp id,1 revision from fixture;
create temp table data_submissions on commit drop as select org org_id,grp group_id,sid id,applicant applicant_id,
 1 revision,'submitted'::text status,null::uuid replaces_id,now() updated_at from fixture;
create temp table attachment_destinations(id uuid) on commit drop;
create temp table group_takeover_v1(org_id uuid,group_id uuid,minutes int) on commit drop;
create temp table group_assignments_v1(org_id uuid,group_id uuid,submission_id uuid primary key,handler uuid,assigned_at timestamptz,sequence_no int) on commit drop;
create temp table task_history_v1(org_id uuid,group_id uuid,submission_id uuid,sequence_no int,actor_id uuid,previous_id uuid,handler uuid,reason text) on commit drop;
create temp table data_case_workflow(submission_id uuid primary key,state text,decision text,closed_at timestamptz) on commit drop;
create temp table data_case_events(submission_id uuid,revision int,actor_id uuid,state text,reason text) on commit drop;
create temp table audit(actor_id uuid,org_id uuid,target_id uuid,subject_principal_id uuid,event text,group_revision int) on commit drop;
create function pg_temp.actor() returns uuid language sql as $$select actor from pg_temp.fixture$$;
create function pg_temp.annual_term_v1(uuid) returns setof int language sql as $$select 1$$;
create function pg_temp.require_data_processing() returns void language plpgsql as $$begin return;end$$;
create function pg_temp.group_directory_lock(uuid,uuid) returns void language plpgsql as $$begin return;end$$;
create function pg_temp.group_directory_summary(uuid,uuid,uuid) returns jsonb language sql as $$select '{"myRole":"Manager","revision":1,"status":"paused"}'::jsonb$$;
create function pg_temp.stage_access_v1(pg_temp.data_submissions,uuid) returns int language sql as $$select access_level from pg_temp.fixture$$;
create function pg_temp.data_case_state(uuid) returns jsonb language sql as $$select '{"state":"received"}'::jsonb$$;
create function pg_temp.data_staff_role(uuid,uuid,uuid) returns text language sql as $$select 'Processor'::text$$;
create function pg_temp.takeover_ready_v1(uuid,int) returns boolean language sql as $$select false$$;
create function pg_temp.active_cover_v1(pg_temp.data_submissions,uuid) returns setof int language sql as $$select 1 where false$$;
create function pg_temp.data_staff_detail(uuid,uuid,uuid) returns jsonb language sql as $$select '{"allowedCommands":["start_review"]}'::jsonb$$;
do $copy$
declare f regprocedure; ddl text;
begin
 foreach f in array array[
   'tw_identity.group_dashboard_v1(jsonb)','tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text)',
   'public.tw_group_dashboard_v1(jsonb)','public.tw_d1_staff_command(uuid,uuid,uuid,integer,text,text)'
 ]::regprocedure[] loop
   ddl:=replace(replace(replace(pg_get_functiondef(f),'tw_identity.','pg_temp.'),'tw_billing_private.','pg_temp.'),'FUNCTION public.','FUNCTION pg_temp.');
   ddl:=replace(ddl,'SECURITY DEFINER','SECURITY INVOKER');
   if ddl not like 'CREATE OR REPLACE FUNCTION pg_temp.%' or ddl ~ '(tw_identity|tw_billing_private|public|auth)\.' then raise exception 'Check dependencies';end if;
   execute ddl;
 end loop;
end $copy$;
do $verify$
declare f record; input jsonb; diag text; change jsonb;
begin
 select * into strict f from fixture;
 input:=jsonb_build_object('organizationId',f.org,'groupId',f.grp,'groupRevision',1,'submissionId',f.sid,
  'confirm',true,'action','assign','handler',f.first_actor,'caseRevision',1,'sequence',0);
 perform pg_temp.tw_group_dashboard_v1(input);
 update fixture set actor=second_actor;
 foreach change in array array['{}'::jsonb,jsonb_build_object('handler',f.second_actor),jsonb_build_object('groupRevision',0)] loop
  begin
   perform pg_temp.tw_group_dashboard_v1(input||change);raise exception 'Stale assignment accepted';
  exception when sqlstate 'PGRST' then
   get stacked diagnostics diag=pg_exception_detail;
   if (diag::jsonb->>'status') is distinct from '409' or sqlerrm::jsonb->>'code' is distinct from '40001' then raise;end if;
  end;
 end loop;
 begin
  perform pg_temp.tw_group_dashboard_v1(input||'{"sequence":1}'::jsonb);raise exception 'Invalid handoff accepted';
 exception when invalid_parameter_value then null;end;
 update fixture set access_level=1;
 begin
  perform pg_temp.tw_group_dashboard_v1(input);raise exception 'Read-only assignment accepted';
 exception when insufficient_privilege then null;end;
 update fixture set access_level=2,actor=first_actor;
 perform pg_temp.tw_d1_staff_command(f.org,f.grp,f.sid,1,'start_review','');
 update fixture set actor=second_actor;
 begin
  perform pg_temp.tw_d1_staff_command(f.org,f.grp,f.sid,1,'start_review','');raise exception 'Stale review accepted';
 exception when sqlstate 'PGRST' then
  get stacked diagnostics diag=pg_exception_detail;
  if (diag::jsonb->>'status') is distinct from '409' or sqlerrm::jsonb->>'code' is distinct from '40001' then raise;end if;
 end;
 if (select count(*) from task_history_v1)<>1 or (select count(*) from audit)<>2
 or (select count(*) from data_case_events)<>1 or (select revision from data_submissions)<>2
 or (select handler from group_assignments_v1) is distinct from f.first_actor then raise exception 'Write duplicated';end if;
end $verify$;
select 'one assignment, one review, rejected stale claims, preserved permission and input checks' as result;
rollback;
