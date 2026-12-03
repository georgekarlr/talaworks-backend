\set ON_ERROR_STOP on
begin;
-- Synthetic rows, no real application data or storage.
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'workflow'||i||'@example.invalid',now() from generate_series(1,4) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,4) i;
insert into tw_identity.principals(id) select id from auth.users where email like 'workflow%@example.invalid';
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users where email like 'workflow%@example.invalid';
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001';g uuid:=gen_random_uuid();
 owner_id uuid:='00000000-0000-4000-8000-000000000001';applicant uuid:='00000000-0000-4000-8000-000000000002';
 manager uuid:='00000000-0000-4000-8000-000000000003';viewer uuid:='00000000-0000-4000-8000-000000000004';
 first_step uuid:=gen_random_uuid();second_step uuid:=gen_random_uuid();route_id uuid:=gen_random_uuid();approve_id uuid:=gen_random_uuid();
 field_id uuid:=gen_random_uuid();extra_id uuid:=gen_random_uuid();transition_key uuid:=gen_random_uuid();message_key uuid:=gen_random_uuid();
 form jsonb;definition jsonb;p jsonb;q jsonb;journey uuid;visit uuid;inst1 uuid;unit1 uuid;inst2 uuid;unit2 uuid;role_name text;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_step_assignment_enabled) then raise exception 'Assignment management enabled';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_set_step_assignment(uuid,uuid,integer,uuid,integer,text,uuid[])','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_step_assignment_detail(uuid,uuid,integer,uuid)','EXECUTE')
   or has_table_privilege(role_name,'tw_identity.workflow_step_assignments','SELECT,INSERT,UPDATE,DELETE')
  then raise exception 'Assignment exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Assignment fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true),(org,manager,false),(org,viewer,false);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Registration',owner_id,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner'),(org,g,manager,'Manager'),(org,g,viewer,'Viewer');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'open_authenticated');
 form:=jsonb_build_object('title','Details','instructions','','fields',jsonb_build_array(jsonb_build_object('id',field_id,'type','short_text','label','Details','description','','required',true)));
 definition:=jsonb_build_object('title','Process','steps',jsonb_build_array(
 jsonb_build_object('id',first_step,'title','Registration','allowAdditional',true,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional',jsonb_build_array(jsonb_build_object('id',extra_id,'definition',form)),'routes',jsonb_build_array(jsonb_build_object('id',route_id,'kind','next_step','targetStepId',second_step))),
 jsonb_build_object('id',second_step,'title','Assessment','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',approve_id,'kind','approve')))));
 update tw_identity.data_intake_gate set workflow_publication_enabled=true,workflow_instances_enabled=true,workflow_transitions_enabled=true,workflow_history_enabled=true,workflow_chat_enabled=true where singleton;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_publish(org,g,1,gen_random_uuid(),definition,true);
 update tw_identity.groups set status='active' where id=g;
 insert into tw_identity.workflow_admissions values(org,g,1);
 if not tw_identity.workflow_staff_step_allowed(org,g,1,first_step,manager) or not tw_identity.workflow_staff_step_allowed(org,g,1,second_step,manager) or tw_identity.workflow_staff_step_allowed(org,g,1,first_step,viewer) then raise exception 'Default role intersection incorrect';end if;
 begin perform tw_identity.workflow_set_step_assignment(org,g,1,manager,2,'selected',array[first_step]);raise exception 'Disabled assignment accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_step_assignment_enabled=true where singleton;
 q:=tw_identity.workflow_step_assignment_detail(org,g,1,manager);
 if q->>'mode' is distinct from 'all' then raise exception 'Default selection incorrect';end if;
 begin perform tw_identity.workflow_set_step_assignment(org,g,1,viewer,2,'all','{}'::uuid[]);raise exception 'Viewer elevated';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_set_step_assignment(org,g,1,manager,2,'selected',array[gen_random_uuid()]);raise exception 'Foreign step accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_set_step_assignment(org,g,1,manager,2,'selected',array[first_step,first_step]);raise exception 'Duplicate step accepted';exception when invalid_parameter_value then null;end;
 q:=tw_identity.workflow_set_step_assignment(org,g,1,manager,2,'selected',array[first_step]);
 if q->>'revision' is distinct from '3' or q->'stepIds' is distinct from jsonb_build_array(first_step) or tw_identity.workflow_staff_step_allowed(org,g,1,second_step,manager) then raise exception 'Restriction failed';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform tw_identity.workflow_set_step_assignment(org,g,1,manager,3,'all','{}'::uuid[]);raise exception 'Manager self-authorized';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 p:=tw_identity.workflow_start(org,g,1,gen_random_uuid());
 journey:=(p->>'applicationId')::uuid;visit:=(p->>'visitId')::uuid;inst1:=(p->>'stepInstanceId')::uuid;unit1:=(p->>'submissionId')::uuid;
 perform tw_identity.workflow_save_submission(org,g,journey,visit,inst1,unit1,1,1,jsonb_build_object(field_id::text,'First answer'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 perform tw_identity.workflow_chat_send(org,g,journey,visit,inst1,'staff',message_key,'First step message');
 perform tw_identity.workflow_accept_submission(org,g,journey,visit,inst1,unit1,2,2);
 p:=tw_identity.workflow_transition(org,g,journey,visit,inst1,route_id,3,3,transition_key,false);
 if p->>'outcome' is distinct from 'next_step' or p->'next' is distinct from 'null'::jsonb then raise exception 'Unauthorized next-step receipt leaked';end if;
 if tw_identity.workflow_transition(org,g,journey,visit,inst1,route_id,3,3,transition_key,false) is distinct from p then raise exception 'Redacted replay changed';end if;
 select id into strict inst2 from tw_identity.workflow_step_instances where visit_id=visit and step_id=second_step;
 select id into strict unit2 from tw_identity.workflow_submission_units where visit_id=visit and step_instance_id=inst2 and kind='primary';
 begin perform tw_identity.workflow_unit_detail(org,g,journey,visit,inst2,unit2,'staff');raise exception 'Unauthorized active detail';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_history_unit_detail(org,g,journey,visit,inst2,unit2,'staff');raise exception 'Unauthorized historical detail';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_step_units(org,g,journey,visit,inst2,'staff',null,10);raise exception 'Unauthorized unit list';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_chat_send(org,g,journey,visit,inst2,'staff',gen_random_uuid(),'Forbidden');raise exception 'Unauthorized message';exception when insufficient_privilege then null;end;
 q:=tw_identity.workflow_group_visits(org,g,null,10);
 if jsonb_array_length(q->'items')<>1 or q#>'{items,0,current}' is distinct from 'null'::jsonb then raise exception 'Unauthorized current summary leaked';end if;
 q:=tw_identity.workflow_visit_steps(org,g,journey,visit,'staff',null,10);
 if jsonb_array_length(q->'items')<>1 or q#>>'{items,0,stepInstanceId}' is distinct from inst1::text then raise exception 'Step list leaked';end if;
 q:=tw_identity.workflow_chat_page(org,g,journey,visit,'staff',null,50);
 if q->>'canSend' is distinct from 'false' or exists(select 1 from jsonb_array_elements(q->'items') e where e.value->>'stepInstanceId'=inst2::text) then raise exception 'Conversation leaked';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 q:=tw_identity.workflow_my_journeys(org,null,10);
 if q#>>'{items,0,current,current,stepInstanceId}' is distinct from inst2::text then raise exception 'Applicant discovery restricted';end if;
 perform tw_identity.workflow_save_submission(org,g,journey,visit,inst2,unit2,4,1,jsonb_build_object(field_id::text,'Second answer'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform tw_identity.workflow_accept_submission(org,g,journey,visit,inst2,unit2,5,2);raise exception 'Unauthorized acceptance';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_available_routes(org,g,journey,visit,inst2);raise exception 'Unauthorized route preview';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_step_assignment_enabled=false where singleton;
 if tw_identity.workflow_staff_step_allowed(org,g,1,second_step,manager) then raise exception 'Disabled management widened access';end if;
 update tw_identity.data_intake_gate set workflow_step_assignment_enabled=true where singleton;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_set_step_assignment(org,g,1,manager,3,'selected',array[second_step]);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform tw_identity.workflow_transition(org,g,journey,visit,inst1,route_id,3,3,transition_key,false);raise exception 'Revoked source receipt exposed';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_chat_send(org,g,journey,visit,inst1,'staff',message_key,'First step message');raise exception 'Revoked historical message replay exposed';exception when insufficient_privilege then null;end;
 p:=tw_identity.workflow_accept_submission(org,g,journey,visit,inst2,unit2,5,2);
 if p->>'submissionState' is distinct from 'accepted' then raise exception 'New assignee cannot accept';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_set_step_assignment(org,g,1,manager,4,'selected','{}'::uuid[]);
 if tw_identity.workflow_staff_step_allowed(org,g,1,first_step,manager) or tw_identity.workflow_staff_step_allowed(org,g,1,second_step,manager) or not tw_identity.workflow_staff_step_allowed(org,g,1,second_step,owner_id) then raise exception 'Explicit none or owner recovery wrong';end if;
 p:=tw_identity.workflow_transition(org,g,journey,visit,inst2,approve_id,6,3,gen_random_uuid(),false);
 if p->>'visitState' is distinct from 'approved' then raise exception 'Owner recovery failed';end if;
end $$;
rollback;
