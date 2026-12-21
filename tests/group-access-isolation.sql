-- Run against the installed routines in a fresh session. All rows, identities,
-- grants and writes are temporary. Membership stands in for a paid seat here.
-- The annual capacity suite separately verifies the real seat calculation.
begin;
set local statement_timeout='10s';
create temp table organizations(id uuid,owner_id uuid,status text);
create temp table memberships(org_id uuid,principal_id uuid,status text,can_create_groups boolean default false);
create temp table groups(org_id uuid,id uuid,owner_id uuid,status text,name text,revision int);
create temp table principals(id uuid,state text);
create temp table users(id uuid,email text,email_confirmed_at timestamptz,is_anonymous boolean,banned_until timestamptz);
create temp table group_grants(org_id uuid,group_id uuid,principal_id uuid,preset text,primary key(group_id,principal_id));
create temp table data_intake_gate(singleton boolean,enabled boolean,processing_enabled boolean);
create temp table intake_rule_versions(org_id uuid,group_id uuid,version int,metadata_fields jsonb);
create temp table data_submissions(org_id uuid,group_id uuid,id uuid,applicant_id uuid,status text,
 receipt_id uuid default gen_random_uuid(),rule_version int default 1,revision int default 1,
 metadata_values jsonb default '{}',created_at timestamptz default now(),updated_at timestamptz default now(),
 submitted_at timestamptz default now());
create temp table data_case_workflow(submission_id uuid primary key,state text,decision text,closed_at timestamptz);
create temp table data_case_events(submission_id uuid,revision int,actor_id uuid,state text,reason text,created_at timestamptz default now());
create temp table attachment_rule_versions(org_id uuid,group_id uuid,rule_version int);
create temp table approval_output_rule_versions(org_id uuid,group_id uuid,rule_version int,policy text);
create temp table approval_output_releases(submission_id uuid);
create temp table audit(actor_id uuid,org_id uuid,event text,target_id uuid,subject_principal_id uuid,
 previous_group_role text,new_group_role text,group_revision int);
create function pg_temp.actor() returns uuid language sql stable as $$
 select current_setting('test.actor')::uuid
$$;
create function pg_temp.member_of(uuid,uuid) returns boolean language sql stable as $$
 select exists(select from pg_temp.memberships where org_id=$1 and principal_id=$2 and status='active')
$$;

-- Copy the installed group and submission routines into this session only.
do $copy$
declare name_to_copy text; source_text text;
begin
 foreach name_to_copy in array array['require_data_intake','require_data_processing','group_directory_lock',
  'group_directory_summary','group_directory_list','group_directory_detail','group_directory_command',
  'data_case_public_history','data_case_state','data_submission_projection','data_staff_role',
  'data_staff_list','data_staff_detail','data_staff_command'] loop
  select pg_get_functiondef(oid) into strict source_text from pg_proc
   where pronamespace='tw_identity'::regnamespace and proname=name_to_copy;
  source_text:=replace(replace(source_text,'tw_identity.','pg_temp.'),'auth.users','pg_temp.users');
  if source_text not like 'CREATE OR REPLACE FUNCTION pg_temp.%'
    or source_text ~ '(tw_[a-z_]+|auth|public)[.]' then raise exception 'Unexpected schema in %',name_to_copy;end if;
  execute source_text;
 end loop;
end $copy$;

do $roles$
declare
 org uuid:=gen_random_uuid(); other_org uuid:=gen_random_uuid(); owner_id_test uuid:=gen_random_uuid();
 staff uuid:=gen_random_uuid(); applicant uuid:=gen_random_uuid(); g1 uuid:=gen_random_uuid(); g2 uuid:=gen_random_uuid();
 first_case uuid:=gen_random_uuid(); second_case uuid:=gen_random_uuid(); result jsonb;
begin
 insert into pg_temp.organizations values(org,owner_id_test,'active'),(other_org,owner_id_test,'active');
 insert into pg_temp.memberships values(org,owner_id_test,'active'),(org,staff,'active');
 insert into pg_temp.principals values(owner_id_test,'active'),(staff,'active');
 insert into pg_temp.users values(owner_id_test,'owner@example.invalid',now(),false,null),(staff,'staff@example.invalid',now(),false,null);
 insert into pg_temp.groups values(org,g1,owner_id_test,'active','A',1),(org,g2,owner_id_test,'active','B',1);
 insert into pg_temp.group_grants values(org,g1,owner_id_test,'Owner'),(org,g2,owner_id_test,'Owner');
 insert into pg_temp.data_intake_gate values(true,true,true);
 insert into pg_temp.intake_rule_versions values(org,g1,1,'[]'),(org,g2,1,'[]');
 insert into pg_temp.data_submissions(org_id,group_id,id,applicant_id,status)
  values(org,g1,first_case,applicant,'submitted'),(org,g2,second_case,applicant,'submitted');
 perform set_config('test.actor',staff::text,true);
 if pg_temp.group_directory_list(org)->'groups' is distinct from '[]'::jsonb
  or pg_temp.data_staff_list(org)->'items' is distinct from '[]'::jsonb then raise exception 'Unassigned group visible';end if;
 begin
  perform pg_temp.group_directory_list(other_org);
  raise exception 'Wrong organization';
 exception when insufficient_privilege then null;end;

 perform set_config('test.actor',owner_id_test::text,true);
 perform pg_temp.group_directory_command(org,g1,1,'assign_role',staff,'Processor');
 perform pg_temp.group_directory_command(org,g2,1,'assign_role',staff,'Viewer');
 perform set_config('test.actor',staff::text,true);
 if pg_temp.data_staff_detail(org,g1,first_case)->'allowedCommands' is distinct from '["start_review"]'::jsonb
  or pg_temp.data_staff_detail(org,g2,second_case)->'allowedCommands' is distinct from '[]'::jsonb
  or jsonb_array_length(pg_temp.data_staff_list(org)->'items')<>2 then raise exception 'Unexpected staff permissions';end if;
 begin
  perform pg_temp.data_staff_command(org,g2,second_case,1,'start_review','');
  raise exception 'Viewer started review';
 exception when insufficient_privilege then null;end;

 perform set_config('test.actor',owner_id_test::text,true);
 perform pg_temp.group_directory_command(org,g1,2,'revoke_role',staff,null);
 perform set_config('test.actor',staff::text,true);
 if not pg_temp.member_of(org,staff) then raise exception 'Seat removed';end if;
 begin
  perform pg_temp.data_staff_detail(org,g1,first_case);
  raise exception 'Saved link still readable';
 exception when insufficient_privilege then null;end;
 begin
  perform pg_temp.data_staff_command(org,g1,first_case,1,'start_review','');
  raise exception 'Stale review accepted';
 exception when insufficient_privilege then null;end;
 begin
  perform pg_temp.group_directory_detail(org,g1);
  raise exception 'Removed directory readable';
 exception when insufficient_privilege then null;end;
 result:=pg_temp.data_staff_list(org);
 if jsonb_array_length(result->'items') is distinct from 1 or result#>>'{items,0,submissionId}' is distinct from second_case::text
  or pg_temp.group_directory_list(org)#>>'{groups,0,groupId}' is distinct from g2::text
  or pg_temp.data_staff_detail(org,g2,second_case)->'allowedCommands' is distinct from '[]'::jsonb
  or exists(select from pg_temp.data_case_events) then raise exception 'Viewer or case state changed';end if;
 update pg_temp.memberships set status='revoked' where principal_id=staff;
 begin
  perform pg_temp.data_staff_detail(org,g2,second_case);
  raise exception 'Former member still has group access';
 exception when insufficient_privilege then null;end;
end $roles$;
select 'passed' as group_access_isolation;
rollback;
