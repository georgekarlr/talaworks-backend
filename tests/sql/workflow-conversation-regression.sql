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
declare org uuid:='20000000-0000-4000-8000-000000000001';g uuid:=gen_random_uuid();dest uuid:=gen_random_uuid();
 owner_id uuid:='00000000-0000-4000-8000-000000000001';applicant uuid:='00000000-0000-4000-8000-000000000002';manager uuid:='00000000-0000-4000-8000-000000000003';other_owner uuid:='00000000-0000-4000-8000-000000000004';
 step_id uuid:=gen_random_uuid();dest_step uuid:=gen_random_uuid();route_id uuid:=gen_random_uuid();field_id uuid:=gen_random_uuid();message_key uuid:=gen_random_uuid();staff_key uuid:=gen_random_uuid();
 form jsonb;definition jsonb;target jsonb;p jsonb;q jsonb;receipt jsonb;journey uuid;visit uuid;inst uuid;unit_id uuid;dest_visit uuid;dest_inst uuid;dest_unit uuid;role_name text;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_history_enabled or workflow_chat_enabled) then raise exception 'Conversation enabled by default';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_chat_send(uuid,uuid,uuid,uuid,uuid,text,uuid,text)','EXECUTE')
  or has_function_privilege(role_name,'tw_identity.workflow_chat_page(uuid,uuid,uuid,uuid,text,bigint,integer)','EXECUTE')
  or has_function_privilege(role_name,'tw_identity.workflow_my_journeys(uuid,uuid,integer)','EXECUTE')
  or has_function_privilege(role_name,'tw_identity.workflow_history_unit_detail(uuid,uuid,uuid,uuid,uuid,uuid,text)','EXECUTE') then raise exception 'Conversation command exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Conversation fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true),(org,manager,false),(org,other_owner,true);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Source group',owner_id,'paused'),(dest,org,'Destination group',other_owner,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner'),(org,g,manager,'Manager'),(org,dest,other_owner,'Owner');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'allowlist'),(org,dest,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,g,applicant,owner_id),(org,dest,applicant,other_owner);
 form:=jsonb_build_object('title','Details','instructions','','fields',jsonb_build_array(jsonb_build_object('id',field_id,'type','short_text','label','Details','description','','required',true)));
 target:=jsonb_build_object('title','Destination','steps',jsonb_build_array(jsonb_build_object('id',dest_step,'title','Assessment','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'kind','approve')))));
 definition:=jsonb_build_object('title','Source','steps',jsonb_build_array(jsonb_build_object('id',step_id,'title','Registration','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',route_id,'kind','next_group','targetGroupId',dest,'targetVersion',1,'targetStepId',dest_step)))));
 update tw_identity.data_intake_gate set workflow_publication_enabled=true,workflow_instances_enabled=true,workflow_transitions_enabled=true where singleton;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',other_owner,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 perform tw_identity.workflow_publish(org,dest,1,gen_random_uuid(),target,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_publish(org,g,1,gen_random_uuid(),definition,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',other_owner,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 perform tw_identity.workflow_accept_route(org,g,1,step_id,route_id,dest,2,true);
 update tw_identity.groups set status='active' where id in (g,dest);
 insert into tw_identity.workflow_admissions values(org,g,1),(org,dest,1);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 p:=tw_identity.workflow_start(org,g,1,gen_random_uuid());
 journey:=(p->>'applicationId')::uuid;visit:=(p->>'visitId')::uuid;inst:=(p->>'stepInstanceId')::uuid;unit_id:=(p->>'submissionId')::uuid;
 begin perform tw_identity.workflow_my_journeys(org,null,10);raise exception 'Disabled history readable';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_history_enabled=true where singleton;
 q:=tw_identity.workflow_my_journeys(org,null,10);
 if jsonb_array_length(q->'items')<>1 or q#>>'{items,0,current,current,primarySubmissionId}' is distinct from unit_id::text then raise exception 'Current unit not discovered';end if;
 begin perform tw_identity.workflow_chat_page(org,g,journey,visit,'applicant',null,10);raise exception 'Disabled chat readable';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_chat_enabled=true where singleton;
 receipt:=tw_identity.workflow_chat_send(org,g,journey,visit,inst,'applicant',message_key,'Hello');
 if receipt->>'sequence' is distinct from '2' or receipt->>'author' is distinct from 'applicant' or receipt->>'mine' is distinct from 'true' then raise exception 'First message projection wrong';end if;
 if tw_identity.workflow_chat_send(org,g,journey,visit,inst,'applicant',message_key,'Hello') is distinct from receipt then raise exception 'Message replay differs';end if;
 begin perform tw_identity.workflow_chat_send(org,g,journey,visit,inst,'applicant',message_key,'Changed');raise exception 'Changed replay accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.workflow_chat_send(org,g,journey,visit,inst,'staff',gen_random_uuid(),'Impersonation');raise exception 'Applicant impersonated staff';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_chat_send(org,g,journey,visit,inst,'applicant',gen_random_uuid(),'   ');raise exception 'Blank message accepted';exception when invalid_parameter_value then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 p:=tw_identity.workflow_chat_send(org,g,journey,visit,inst,'staff',staff_key,'Please complete the form');
 if p->>'sequence' is distinct from '3' or p->>'author' is distinct from 'staff' then raise exception 'Staff message projection wrong';end if;
 q:=tw_identity.workflow_chat_page(org,g,journey,visit,'staff',null,2);
 if q->>'nextBefore' is distinct from '2' or q#>>'{items,0,mine}' is distinct from 'true' or q#>>'{items,1,mine}' is distinct from 'false' then raise exception 'Conversation cursor or author wrong';end if;
 q:=tw_identity.workflow_chat_page(org,g,journey,visit,'staff',2,2);
 if jsonb_array_length(q->'items')<>1 or q#>>'{items,0,kind}' is distinct from 'status_changed' or q#>>'{items,0,stepInstanceId}' is distinct from inst::text or q->'nextBefore' is distinct from 'null'::jsonb then raise exception 'Older status page wrong';end if;
 begin perform tw_identity.workflow_chat_page(org,g,journey,visit,'staff',null,51);raise exception 'Oversize page accepted';exception when invalid_parameter_value then null;end;
 if (select revision from tw_identity.workflow_visits where id=visit)<>1 then raise exception 'Chat changed workflow revision';end if;
 q:=tw_identity.workflow_history_unit_detail(org,g,journey,visit,inst,unit_id,'staff');
 if q->'answers' is distinct from 'null'::jsonb then raise exception 'Draft answers leaked';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 perform tw_identity.workflow_save_submission(org,g,journey,visit,inst,unit_id,1,1,jsonb_build_object(field_id::text,'Submitted answer'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 perform tw_identity.workflow_accept_submission(org,g,journey,visit,inst,unit_id,2,2);
 perform tw_identity.workflow_transition(org,g,journey,visit,inst,route_id,3,3,gen_random_uuid(),false);
 select id into strict dest_visit from tw_identity.workflow_visits where application_id=journey and group_id=dest;
 select id into strict dest_inst from tw_identity.workflow_step_instances where visit_id=dest_visit;
 select id into strict dest_unit from tw_identity.workflow_submission_units where visit_id=dest_visit;
 q:=tw_identity.workflow_chat_page(org,g,journey,visit,'staff',null,10);
 if q->>'canSend' is distinct from 'false' or q#>>'{items,0,officialStatus}' is distinct from 'transferred' or q#>>'{items,0,stepInstanceId}' is distinct from inst::text then raise exception 'Closed source conversation wrong';end if;
 begin perform tw_identity.workflow_chat_send(org,g,journey,visit,inst,'staff',gen_random_uuid(),'Too late');raise exception 'Closed visit writable';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_chat_page(org,dest,journey,dest_visit,'staff',null,10);raise exception 'Source staff read destination';exception when insufficient_privilege then null;end;
 q:=tw_identity.workflow_history_unit_detail(org,g,journey,visit,inst,unit_id,'staff');
 if q->'answers'->>field_id::text is distinct from 'Submitted answer' then raise exception 'Closed submission not readable';end if;
 q:=tw_identity.workflow_group_visits(org,g,null,10);
 if jsonb_array_length(q->'items')<>1 or q#>>'{items,0,visitId}' is distinct from visit::text then raise exception 'Staff group discovery wrong';end if;
 -- The receiving owner can open only the new visit. A transfer does not
 -- carry the previous group's chat or submitted answers into that visit.
 perform set_config('request.jwt.claims',jsonb_build_object('sub',other_owner,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 q:=tw_identity.workflow_chat_page(org,dest,journey,dest_visit,'staff',null,10);
 if jsonb_array_length(q->'items') is distinct from 1 or q#>>'{items,0,stepInstanceId}' is distinct from dest_inst::text
 then raise exception 'Unexpected receiving conversation';end if;
 begin perform tw_identity.workflow_chat_page(org,g,journey,visit,'staff',null,10);raise exception 'Receiving staff read source chat';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_chat_page(org,dest,journey,visit,'staff',null,10);raise exception 'Receiving staff mixed visit scopes';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_history_unit_detail(org,g,journey,visit,inst,unit_id,'staff');raise exception 'Receiving staff read source answers';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 q:=tw_identity.workflow_my_visits(org,journey,null,1);
 if q->>'nextAfter' is distinct from '1' or q#>>'{items,0,visitId}' is distinct from visit::text then raise exception 'Journey first visit page wrong';end if;
 q:=tw_identity.workflow_my_visits(org,journey,1,1);
 if q#>>'{items,0,visitId}' is distinct from dest_visit::text or q->'nextAfter' is distinct from 'null'::jsonb then raise exception 'Journey next visit page wrong';end if;
 q:=tw_identity.workflow_my_journeys(org,null,10);
 if q#>>'{items,0,current,visitId}' is distinct from dest_visit::text then raise exception 'Current group not discovered';end if;
 q:=tw_identity.workflow_visit_steps(org,dest,journey,dest_visit,'applicant',null,10);
 if q#>>'{items,0,stepInstanceId}' is distinct from dest_inst::text then raise exception 'Step history wrong';end if;
 q:=tw_identity.workflow_step_units(org,dest,journey,dest_visit,dest_inst,'applicant',null,10);
 if q#>>'{items,0,submissionId}' is distinct from dest_unit::text then raise exception 'Submission history wrong';end if;
 if tw_identity.workflow_chat_send(org,g,journey,visit,inst,'applicant',message_key,'Hello') is distinct from receipt then raise exception 'Authorized historical replay changed';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 update tw_identity.data_intake_gate set workflow_owner_deletion_enabled=true where singleton;
 perform tw_identity.workflow_request_owner_deletion(org,g,visit,4,gen_random_uuid(),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin perform tw_identity.workflow_chat_page(org,g,journey,visit,'applicant',null,10);raise exception 'Frozen conversation readable';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_chat_send(org,g,journey,visit,inst,'applicant',message_key,'Hello');raise exception 'Frozen replay readable';exception when insufficient_privilege then null;end;
 q:=tw_identity.workflow_my_visits(org,journey,null,10);
 if jsonb_array_length(q->'items')<>1 or q#>>'{items,0,visitId}' is distinct from dest_visit::text then raise exception 'Frozen visit visible or unrelated group removed';end if;
 q:=tw_identity.workflow_chat_page(org,dest,journey,dest_visit,'applicant',null,10);
 if q->>'canSend' is distinct from 'true' or jsonb_array_length(q->'items')<>1 then raise exception 'Destination affected by source freeze';end if;
 delete from tw_identity.group_applicants where group_id=dest and principal_id=applicant;
 begin perform tw_identity.workflow_chat_page(org,dest,journey,dest_visit,'applicant',null,10);raise exception 'Revoked applicant read chat';exception when insufficient_privilege then null;end;
 q:=tw_identity.workflow_my_journeys(org,null,10);
 if jsonb_array_length(q->'items')<>0 then raise exception 'Inaccessible journey still discoverable';end if;
end $$;
rollback;
