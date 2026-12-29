-- Run after the revocation migration as the migration role. Only temporary fixtures.
-- The access logic below is copied at run time from installed functions, with
-- temp relations and a fixture clock instead of the statement timestamp.
begin;
set local statement_timeout='12s';
create temp table fixture(org uuid,grp uuid,owner_id uuid,viewer uuid,sid uuid,actor uuid,cutoff timestamptz,as_of timestamptz,case_state text) on commit drop;
insert into fixture select gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),null,now(),now(),'received';
update fixture set actor=viewer;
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
create temp table periods on commit drop as select scope_id,target_id,cutoff-interval '1 day' starts_at,
 cutoff-interval '1 day' paid_at,case when sku='TW_ANNUAL' then cutoff+interval '1 year' else cutoff end ends_at from targets,fixture;
create temp table data_submissions on commit drop as select org org_id,grp group_id,sid id,owner_id applicant_id,1 revision,1 rule_version,
 'submitted'::text status,null::jsonb interactive_state from fixture;
create temp table intake_rule_versions on commit drop as select org org_id,grp group_id,1 version,'[]'::jsonb metadata_fields,null::jsonb interactive_definition from fixture;
create temp table stage_limits_v1(org_id uuid,group_id uuid,principal_id uuid,stage_id uuid,permission text) on commit drop;
create temp table approval_output_releases(submission_id uuid) on commit drop;
create temp table audit(actor_id uuid,org_id uuid,event text,target_id uuid,subject_principal_id uuid,previous_group_role text,new_group_role text,group_revision int,revocation_note text) on commit drop;

-- No login, payment, notifications or writes outside this session. Stub only unrelated dependencies.
create function pg_temp.actor() returns uuid language sql stable as $$select actor from pg_temp.fixture$$;
create function pg_temp.as_of_time() returns timestamptz language sql stable as $$select as_of from pg_temp.fixture$$;
create function pg_temp.legacy_units(uuid,timestamptz) returns table(target_id text,sku text,unit_bytes bigint,starts_at timestamptz,ends_at timestamptz)
 language sql stable as $$select null::text,null::text,0::bigint,null::timestamptz,null::timestamptz where false$$;
create function pg_temp.last_subscription_end_v1(uuid) returns timestamptz language sql stable as $$select null::timestamptz$$;
create function pg_temp.require_data_processing() returns void language plpgsql as $$begin return;end$$;
create function pg_temp.group_directory_lock(uuid,uuid) returns void language plpgsql as $$begin return;end$$;
create function pg_temp.data_case_state(uuid) returns jsonb language sql stable as $$select jsonb_build_object('state',case_state) from pg_temp.fixture$$;
create function pg_temp.stage_outputs_v1(pg_temp.data_submissions) returns table(org_id uuid,group_id uuid,rule_version int,policy text)
 language sql stable as $$select null::uuid,null::uuid,1,'status_only'::text where false$$;
create function pg_temp.data_submission_projection(pg_temp.data_submissions) returns jsonb language sql stable as $$select jsonb_build_object('id',$1.id)$$;
create function pg_temp.applicant_label_v1(uuid) returns text language sql stable as $$select 'QA'::text$$;
create function pg_temp.authored_workflow_v1(uuid,jsonb) returns jsonb language sql stable as $$select $2$$;
create function pg_temp.appointment_pending_v1(pg_temp.data_submissions) returns boolean language sql stable as $$select false$$;
create function pg_temp.org_projection(uuid,uuid) returns jsonb language sql stable as $$select '{}'::jsonb$$;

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
 'tw_identity.revoke_member(uuid,uuid,text)','tw_identity.revoke_member(uuid,uuid)'
 ]::regprocedure[] loop
  ddl:=replace(replace(replace(pg_get_functiondef(f),'tw_identity.','pg_temp.'),'tw_terms_v2.','pg_temp.'),'tw_billing_private.','pg_temp.');
  ddl:=replace(replace(ddl,'statement_timestamp()','pg_temp.as_of_time()'),'SECURITY DEFINER','SECURITY INVOKER');
  if ddl not like 'CREATE OR REPLACE FUNCTION pg_temp.%' or ddl like '%tw\_%' escape '\' then raise exception 'Review dependency %',f;end if;
  execute ddl;
 end loop;
end $copy$;

create function pg_temp.check_case(expected boolean) returns void language plpgsql as $$
declare q pg_temp.fixture%rowtype; d jsonb;
begin
 select * into strict q from pg_temp.fixture;
 if not pg_temp.member_of(q.org,q.owner_id) then raise exception 'Owner lost access';end if;
 begin
  d:=pg_temp.data_staff_detail(q.org,q.grp,q.sid);
  if not expected or d->'allowedCommands' is distinct from '[]'::jsonb or (d#>>'{submission,id}')::uuid is distinct from q.sid
    then raise exception 'Unexpected detail or commands'; end if;
 exception when insufficient_privilege then if expected then raise;end if;
 end;
end$$;

do $check$
declare q fixture%rowtype; i int; cmd text; states text[]:=array['received','in_review','in_review','approved']; n integer:=0;
begin
 select * into strict q from fixture;
 foreach i in array array[-1,0,1] loop
  update fixture set as_of=cutoff+i*interval '1 microsecond';
  if pg_temp.access_v1(q.org,q.viewer) is distinct from (case when i<0 then 'active' else 'seat_required' end)
  then raise exception 'Incorrect staff eligibility at %',i;end if;
  perform pg_temp.check_case(i<0);
 end loop;
 -- Also cross an actual short time boundary on the independent synthetic term.
 update periods set ends_at=clock_timestamp()+interval '300 milliseconds' where target_id='TW_STAFF';
 update fixture set as_of=clock_timestamp();
 perform pg_temp.check_case(true);
 perform pg_sleep(.35);
 update fixture set as_of=clock_timestamp();
 perform pg_temp.check_case(false);
 if not exists(select from group_grants where principal_id=q.viewer) then raise exception 'Expiry removed role';end if;
 update periods set ends_at=ends_at+interval '1 day' where target_id='TW_STAFF';
 perform pg_temp.check_case(true);
 delete from group_grants where principal_id=q.viewer;
 perform pg_temp.check_case(false);
 insert into group_grants values(q.org,q.grp,q.viewer,'Viewer');
 foreach cmd in array array['start_review','approve','reject','close'] loop
  n:=n+1;
  update fixture set case_state=states[n];
  perform pg_temp.check_case(true);
  begin
   perform pg_temp.data_staff_command(q.org,q.grp,q.sid,1,cmd,'QA');
   raise exception 'Viewer command unexpectedly accepted';
  exception when insufficient_privilege then null;end;
 end loop;
 begin perform pg_temp.revoke_member(q.org,q.owner_id,'Denied');
  raise exception 'Viewer revoked owner';exception when insufficient_privilege then null;end;
 update fixture set actor=owner_id;
 begin perform pg_temp.revoke_member(q.org,q.owner_id,'Denied');
  raise exception 'Owner revoked self';exception when invalid_parameter_value then null;end;
 begin perform pg_temp.revoke_member(q.org,q.viewer,repeat('a',501));
  raise exception 'Overlong note accepted';exception when invalid_parameter_value then null;end;
 if exists(select from audit) or not pg_temp.member_of(q.org,q.viewer) then raise exception 'Denied request had effects';end if;
 perform pg_temp.revoke_member(q.org,q.viewer,E' QA note\t ');
 begin perform pg_temp.revoke_member(q.org,q.viewer,'Duplicate');
  raise exception 'Duplicate revocation';exception when insufficient_privilege then null;end;
 if (select count(*) from audit)<>2 or (select count(*) from audit where event='membership_revoked' and revocation_note='QA note' and actor_id=q.owner_id and target_id=q.viewer)<>1
 or exists(select from audit where event<>'membership_revoked' and revocation_note is not null)
 or exists(select from group_grants where principal_id=q.viewer)
 or exists(select from seat_preferences_v1 where q.viewer=any(priority))
 or pg_temp.member_of(q.org,q.viewer) then raise exception 'Wrong revocation effects';end if;
 update memberships set status='active' where principal_id=q.viewer;
 perform pg_temp.revoke_member(q.org,q.viewer);
 if (select count(*) from audit where event='membership_revoked' and revocation_note is null)<>1 then raise exception 'Legacy revocation';end if;
 update memberships set status='active' where principal_id=q.viewer;
 perform pg_temp.revoke_member(q.org,q.viewer,repeat('a',500));
 if (select count(*) from audit where char_length(revocation_note)=500)<>1 then raise exception '500 character note';end if;
end $check$;
select 'passed' as seat_cutoff_role_renewal_commands_and_notes;
rollback;
