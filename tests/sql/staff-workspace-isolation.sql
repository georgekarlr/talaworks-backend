-- Rollback-only QA. Copy installed access/command routines into this session.
-- The actor, file destinations and object metadata are synthetic. No storage calls or live record changes.
begin;
set local statement_timeout='12s';
create temp table fixture(org uuid,grp uuid,owner_id uuid,viewer uuid,sid uuid,actor uuid,cutoff timestamptz,as_of timestamptz) on commit drop;
insert into fixture select gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),null,now(),now();
update fixture set actor=viewer,as_of=cutoff-interval '1 hour';
insert into fixture select gen_random_uuid(),gen_random_uuid(),owner_id,viewer,gen_random_uuid(),viewer,cutoff+interval '5 days',as_of from fixture;
create temp table organizations on commit drop as select org id,owner_id,'active'::text status from fixture;
create temp table memberships on commit drop as
 select org org_id,x principal_id,gen_random_uuid() id,now() joined_at,true can_create_groups,'active'::text status
 from fixture,lateral unnest(array[owner_id,viewer]) x;
create temp table groups on commit drop as select org org_id,grp id,owner_id,'Private QA'::text name,'paused'::text status,1 revision from fixture;
create temp table group_grants on commit drop as
 select org org_id,grp group_id,viewer principal_id,'Viewer'::text preset from fixture
 union all select org,grp,owner_id,'Owner' from fixture;
create temp table organization_database_quota_v1 on commit drop as select org org_id,0 additional_gb from fixture;
create temp table seat_preferences_v1 on commit drop as select org org_id,array[viewer] priority,1 revision,now() updated_at from fixture;
create temp table targets on commit drop as select org scope_id,sku target_id,sku,0::bigint unit_bytes from fixture,lateral unnest(array['TW_ANNUAL','TW_STAFF']) sku;
create temp table periods on commit drop as select scope_id,target_id,cutoff-interval '10 days' starts_at,
 cutoff-interval '10 days' paid_at,case when sku='TW_ANNUAL' then cutoff+interval '1 year' else cutoff end ends_at from targets join fixture on scope_id=org;
create temp table data_submissions on commit drop as select org org_id,grp group_id,sid id,owner_id applicant_id,1 revision,1 rule_version,
 'submitted'::text status,null::jsonb interactive_state from fixture;
create temp table intake_rule_versions on commit drop as select org org_id,grp group_id,1 version,'[]'::jsonb metadata_fields,null::jsonb interactive_definition from fixture;
create temp table stage_limits_v1(org_id uuid,group_id uuid,principal_id uuid,stage_id uuid,permission text) on commit drop;
create temp table approval_output_releases(submission_id uuid) on commit drop;
create temp table audit(actor_id uuid,org_id uuid,event text,target_id uuid,subject_principal_id uuid,previous_group_role text,new_group_role text,group_revision int,revocation_note text) on commit drop;

-- No login, payment, notifications or writes outside this session. Stub only unrelated dependencies.
create function pg_temp.actor() returns uuid language sql stable as $$select distinct actor from pg_temp.fixture$$;
create function pg_temp.as_of_time() returns timestamptz language sql stable as $$select coalesce(min(as_of),clock_timestamp()) from pg_temp.fixture$$;
create function pg_temp.legacy_units(uuid,timestamptz) returns table(target_id text,sku text,unit_bytes bigint,starts_at timestamptz,ends_at timestamptz)
 language sql stable as $$select null::text,null::text,0::bigint,null::timestamptz,null::timestamptz where false$$;
create function pg_temp.last_subscription_end_v1(uuid) returns timestamptz language sql stable as $$select null::timestamptz$$;
create function pg_temp.require_data_processing() returns void language plpgsql as $$begin return;end$$;
create function pg_temp.data_submission_projection(pg_temp.data_submissions) returns jsonb language sql stable as $$select jsonb_build_object('id',$1.id)$$;
create function pg_temp.applicant_label_v1(uuid) returns text language sql stable as $$select 'QA'::text$$;
create function pg_temp.authored_workflow_v1(uuid,jsonb) returns jsonb language sql stable as $$select $2$$;
create function pg_temp.appointment_pending_v1(pg_temp.data_submissions) returns boolean language sql stable as $$select false$$;

-- Use relation shapes only. These temp tables have no billing or file triggers.
alter table pg_temp.group_grants add primary key(group_id,principal_id);
alter table pg_temp.data_submissions add column created_at timestamptz default now(),add column submitted_at timestamptz default now(),
 add column updated_at timestamptz default now(),add column retry_of uuid,add column replaces_id uuid;
create temp table data_case_workflow(submission_id uuid primary key,state text,decision text,closed_at timestamptz) on commit drop;
do $tables$
declare t text;
begin
 foreach t in array array['attachment_reservations','attachment_destinations','committed_attachments','attachment_transfer_attempts',
 'attachment_rule_versions','file_links_v1','stage_visits_v1','connected_visits_v1','output_receipts','case_messages_v1',
 'data_case_events','approval_output_rule_versions'] loop
 execute format('create temp table %I on commit drop as select * from tw_identity.%I with no data',t,t);
 end loop;
end $tables$;
create temp table principals on commit drop as select gen_random_uuid() id,'active'::text state;
create temp table test_users on commit drop as select id,now() email_confirmed_at,false is_anonymous,null::timestamptz banned_until from principals;
insert into memberships select f.org,p.id,gen_random_uuid(),now()+interval '2 hours',false,'active' from fixture f,principals p;
create temp table data_intake_gate on commit drop as select true singleton,true attachment_downloads_enabled,true attachment_pages_enabled;
create temp table files on commit drop as select f.*,gen_random_uuid() dst,gen_random_uuid() rid,
 gen_random_uuid() slot,gen_random_uuid() aid,gen_random_uuid() obj from fixture f;
insert into attachment_destinations(id,org_id,group_id,mode,enabled,verified_at)
 select dst,org,grp,'talaworks_managed',true,now() from files;
insert into attachment_rule_versions(org_id,group_id,rule_version,destination_id,mode,slots)
 select org,grp,1,dst,'talaworks_managed',jsonb_build_array(jsonb_build_object('slotId',slot,'label','Test slot')) from files;
insert into attachment_reservations(id,org_id,group_id,submission_id,applicant_id,rule_version,slot_id,expected_bytes,expected_mime,destination_id,object_id)
 select rid,org,grp,sid,owner_id,1,slot,42,'application/pdf',dst,obj from files;
insert into committed_attachments(id,reservation_id) select aid,rid from files;
insert into attachment_transfer_attempts(reservation_id,state) select rid,'committed' from files;

-- Infrastructure and rendering functions do not participate in authorization.
create function pg_temp.require_data_intake() returns void language plpgsql as $$begin return;end$$;
create function pg_temp.require_attachment_planning() returns void language plpgsql as $$begin return;end$$;
create function pg_temp.runtime_destination_configured(uuid) returns boolean language sql stable as $$select exists(select from pg_temp.files where dst=$1)$$;
create function pg_temp.runtime_destination_registered(uuid) returns boolean language sql stable as $$select pg_temp.runtime_destination_configured($1)$$;
create function pg_temp.follow_slots_v1(jsonb) returns jsonb language sql immutable as $$select '[]'::jsonb$$;
create function pg_temp.own_contribution_v1(jsonb,uuid,uuid) returns boolean language sql immutable as $$select false$$;
create function pg_temp.outcome_for_v1(pg_temp.data_submissions) returns jsonb language sql immutable as $$select '{}'::jsonb$$;
create function pg_temp.receipt_author_v1(pg_temp.data_submissions,uuid,text) returns jsonb language sql immutable as $$select null::jsonb$$;
create function pg_temp.application_timeline_v1(pg_temp.data_submissions,uuid,boolean) returns jsonb language sql immutable as $$select '{}'::jsonb$$;
create function pg_temp.processing_clock_v1(pg_temp.data_submissions) returns jsonb language sql immutable as $$select null::jsonb$$;
create function pg_temp.public_clock_v1(jsonb) returns jsonb language sql immutable as $$select null::jsonb$$;
create function pg_temp.appointment_view_v1(pg_temp.data_submissions,uuid,boolean) returns jsonb language sql immutable as $$select null::jsonb$$;
create function pg_temp.native_applicant_eligible(uuid,uuid) returns boolean language sql immutable as $$select false$$;
create function pg_temp.live_version_v1(uuid,uuid,int) returns boolean language sql immutable as $$select false$$;
create function pg_temp.group_directory_detail(uuid,uuid) returns jsonb language sql immutable as $$select '{}'::jsonb$$;
do $copy$
declare f regprocedure; ddl text;
begin
 foreach f in array array[
 'tw_terms_v2.units(uuid,timestamptz)','tw_billing_private.storage_capacity_v1(uuid,timestamptz)',
 'tw_billing_private.annual_term_v1(uuid)','tw_billing_private.roster_v1(uuid)',
 'tw_billing_private.access_v1(uuid,uuid)','tw_identity.member_of(uuid,uuid)',
 'tw_identity.stage_access_v1(tw_identity.data_submissions,uuid)','tw_identity.group_directory_summary(uuid,uuid,uuid)',
 'tw_identity.data_staff_role(uuid,uuid,uuid)','tw_identity.data_staff_detail(uuid,uuid,uuid)',
 'tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text)','tw_identity.require_owner(uuid,uuid)',
 'tw_identity.group_directory_lock(uuid,uuid)','tw_identity.group_directory_command(uuid,uuid,integer,text,uuid,text)',
 'tw_identity.data_case_public_history(uuid)','tw_identity.data_case_state(uuid)',
 'tw_identity.stage_outputs_v1(tw_identity.data_submissions)','tw_identity.case_activity_v1(jsonb)',
 'tw_identity.attachment_read_scope(uuid)','tw_identity.receipt_files_v1(uuid)',
 'tw_identity.service_attachment_read_target(uuid,uuid)','tw_identity.submitted_attachment_page(uuid,uuid,integer)'
 ]::regprocedure[] loop
  ddl:=replace(replace(replace(pg_get_functiondef(f),'tw_identity.','pg_temp.'),'tw_terms_v2.','pg_temp.'),'tw_billing_private.','pg_temp.');
  ddl:=replace(replace(ddl,'statement_timestamp()','pg_temp.as_of_time()'),'SECURITY DEFINER','SECURITY INVOKER');
  ddl:=replace(ddl,'auth.users','pg_temp.test_users');
  if ddl not like 'CREATE OR REPLACE FUNCTION pg_temp.%' or ddl like '%tw\_%' escape '\' then raise exception 'Review dependency %',f;end if;
  execute ddl;
 end loop;
end $copy$;

create function pg_temp.case_request(f pg_temp.files) returns jsonb language sql stable as $$
 select jsonb_build_object('action','read','timeline','staff','organizationId',f.org,'groupId',f.grp,'submissionId',f.sid)
$$;
create function pg_temp.check_access(f pg_temp.files,allowed boolean) returns void language plpgsql as $$
declare d jsonb; msg jsonb;
begin
 begin
  d:=pg_temp.data_staff_detail(f.org,f.grp,f.sid);
  if not allowed or (d#>>'{submission,id}')::uuid is distinct from f.sid then raise exception 'Detail mismatch';end if;
 exception when insufficient_privilege then if allowed then raise;end if;end;
 begin
  d:=pg_temp.submitted_attachment_page(f.sid,null,1);
  if not allowed or (d#>>'{items,0,attachmentId}')::uuid is distinct from f.aid or jsonb_array_length(d->'items')<>1 then raise exception 'File page mismatch';end if;
 exception when insufficient_privilege then if allowed then raise;end if;end;
 begin
  d:=pg_temp.service_attachment_read_target(f.sid,f.aid);
  if not allowed or (d->>'objectId')::uuid is distinct from f.obj then raise exception 'Download target mismatch';end if;
 exception when insufficient_privilege then if allowed then raise;end if;end;
 begin
  msg:=pg_temp.case_activity_v1(pg_temp.case_request(f)||'{"includeOutputPolicy":true}');
  if not allowed or (msg->>'submissionId')::uuid is distinct from f.sid or msg->'hasApprovalFiles' is distinct from 'false'::jsonb then raise exception 'Activity mismatch';end if;
 exception when insufficient_privilege then if allowed then raise;end if;end;
end$$;
do $checks$
declare f files%rowtype; b files%rowtype; preset_name text; cmd text; grantee uuid; expected text[]; d jsonb; rev int;
begin
 select * into strict f from files order by cutoff limit 1;
 select * into strict b from files where org<>f.org;
 select id into strict grantee from principals;
 perform pg_temp.check_access(f,true);
 perform pg_temp.check_access(b,true);
 if pg_temp.case_activity_v1(pg_temp.case_request(f)) ? 'hasApprovalFiles' then raise exception 'Legacy response changed';end if;
 begin
  perform pg_temp.case_activity_v1(pg_temp.case_request(f)||'{"timeline":"applicant","includeOutputPolicy":true}');
  raise exception 'Wrong audience';exception when invalid_parameter_value then null;end;
 begin perform pg_temp.data_staff_detail(f.org,f.grp,b.sid);raise exception 'Foreign case';exception when insufficient_privilege then null;end;
 begin perform pg_temp.data_staff_detail(f.org,b.grp,b.sid);raise exception 'Foreign group';exception when insufficient_privilege then null;end;
 begin perform pg_temp.service_attachment_read_target(f.sid,b.aid);raise exception 'Foreign file';exception when insufficient_privilege then null;end;
 begin perform pg_temp.service_attachment_read_target(b.sid,f.aid);raise exception 'Mixed identifiers';exception when insufficient_privilege then null;end;
 delete from group_grants where org_id=b.org and principal_id=b.viewer;
 perform pg_temp.check_access(f,true);
 perform pg_temp.check_access(b,false);
 begin perform pg_temp.submitted_attachment_page(b.sid,b.aid,1);raise exception 'Cursor outlived grant';exception when insufficient_privilege then null;end;
 insert into group_grants values(b.org,b.grp,b.viewer,'Viewer');

 -- The staff term in A ends while its base and organization B stay active.
 foreach rev in array array[-1,0,1] loop
  update fixture set as_of=f.cutoff+rev*interval '1 microsecond';
  perform pg_temp.check_access(f,rev<0);
  perform pg_temp.check_access(b,true);
  if not pg_temp.member_of(f.org,f.owner_id) then raise exception 'Base lost';end if;
 end loop;
 -- One continuous test actor, without manual reconfiguration between checks.
 update fixture set as_of=null;
 update periods set ends_at=clock_timestamp()+interval '400 milliseconds' where scope_id=f.org and target_id='TW_STAFF';
 perform pg_temp.check_access(f,true);
 perform pg_sleep(0.45);
 perform pg_temp.check_access(f,false);
 perform pg_temp.check_access(b,true);
 if pg_temp.access_v1(f.org,f.viewer) is distinct from 'seat_required' or not pg_temp.member_of(f.org,f.owner_id)
 or not exists(select from group_grants where principal_id=f.viewer and group_id=f.grp) then raise exception 'Incorrect seat expiry';end if;
 update periods set ends_at=ends_at+interval '1 day' where scope_id=f.org and target_id='TW_STAFF';
 perform pg_temp.check_access(f,true);

 foreach preset_name in array array['Manager','Processor','Approver','Viewer'] loop
  update group_grants set preset=preset_name where principal_id=f.viewer and group_id=f.grp;
  select revision into rev from groups where id=f.grp;
  begin perform pg_temp.group_directory_command(f.org,f.grp,rev,'assign_role',grantee,'Manager');
   raise exception 'Manager escalation';exception when insufficient_privilege then null;end;
  begin perform pg_temp.group_directory_command(f.org,f.grp,rev,'assign_role',grantee,'Viewer');
   if preset_name<>'Manager' then raise exception 'Unauthorized management';end if;
  exception when insufficient_privilege then if preset_name='Manager' then raise;end if;end;
  delete from data_case_workflow;
  update data_submissions set revision=1;
  d:=pg_temp.data_staff_detail(f.org,f.grp,f.sid);
  if d->'allowedCommands' is distinct from (case when preset_name='Viewer' then '[]' else '["start_review"]' end)::jsonb then raise exception 'Wrong intake access';end if;
  if preset_name<>'Viewer' then
   perform pg_temp.data_staff_command(f.org,f.grp,f.sid,1,'start_review','QA');
  else
   begin perform pg_temp.data_staff_command(f.org,f.grp,f.sid,1,'start_review','QA');raise exception 'Viewer start';exception when insufficient_privilege then null;end;
   insert into data_case_workflow values(f.sid,'in_review',null,null);
   update data_submissions set revision=2 where id=f.sid;
  end if;
  expected:=case when preset_name in ('Manager','Approver') then array['approve','reject'] else '{}'::text[] end;
  d:=pg_temp.data_staff_detail(f.org,f.grp,f.sid);
  if d->'allowedCommands' is distinct from to_jsonb(expected) then raise exception 'Wrong decision commands';end if;
  foreach cmd in array array['approve','reject'] loop
   update data_case_workflow set state='in_review',decision=null,closed_at=null where submission_id=f.sid;
   update data_submissions set revision=2 where id=f.sid;
   begin
    d:=pg_temp.data_staff_command(f.org,f.grp,f.sid,2,cmd,'QA');
    if not cmd=any(expected) then raise exception 'Wrong decision access';end if;
    if cmd='approve' then
     if d#>>'{workflow,state}' is distinct from 'approved' then raise exception 'No approval';end if;
     d:=pg_temp.data_staff_command(f.org,f.grp,f.sid,3,'close','QA');
    end if;
    if d#>>'{workflow,state}' is distinct from 'closed' then raise exception 'Missing closure';end if;
   exception when insufficient_privilege then if cmd=any(expected) then raise;end if;end;
  end loop;
  delete from approval_output_rule_versions;
  insert into approval_output_rule_versions(org_id,group_id,rule_version,policy) values(f.org,f.grp,1,'required_files');
  d:=pg_temp.case_activity_v1(pg_temp.case_request(f)||'{"includeOutputPolicy":true}');
  if (d->>'hasApprovalFiles')::boolean is distinct from (preset_name<>'Viewer') then raise exception 'Wrong document policy';end if;
  delete from approval_output_rule_versions;
 end loop;
 if exists(select from data_case_events where submission_id=b.sid) or exists(select from data_submissions where id=b.sid and revision<>1) then raise exception 'Cross-organization write';end if;
end $checks$;
select 'passed' as role_case_file_scope_and_time_checks;
rollback;
