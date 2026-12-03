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
declare org uuid:='20000000-0000-4000-8000-000000000001';g uuid:=gen_random_uuid();owner_id uuid:='00000000-0000-4000-8000-000000000001';
 applicant uuid:='00000000-0000-4000-8000-000000000002';manager uuid:='00000000-0000-4000-8000-000000000003';outsider uuid:='00000000-0000-4000-8000-000000000004';
 s1 uuid:=gen_random_uuid();s2 uuid:=gen_random_uuid();s3 uuid:=gen_random_uuid();
 field_id uuid:=gen_random_uuid();file_id uuid:=gen_random_uuid();opt1 uuid:=gen_random_uuid();opt2 uuid:=gen_random_uuid();
 r1 uuid:=gen_random_uuid();r2 uuid:=gen_random_uuid();r3 uuid:=gen_random_uuid();r4 uuid:=gen_random_uuid();r5 uuid:=gen_random_uuid();
 pub_key uuid:=gen_random_uuid();transition_key uuid:=gen_random_uuid();app_key uuid:=gen_random_uuid();
 form jsonb;file_form jsonb;definition jsonb;guidance jsonb;p jsonb;q jsonb;
 journey uuid;visit uuid;step_instance uuid;unit_id uuid;vr integer;sr integer;role_name text;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_guidance_enabled or workflow_outcome_directions_enabled) then raise exception 'Guidance gate enabled';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_transition(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,uuid,boolean,text,text)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_group_guide(uuid,uuid,integer)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_available_routes(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_transition(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,uuid,boolean)','EXECUTE')
  then raise exception 'Guidance command exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Guidance fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true),(org,manager,false);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Guided registration',owner_id,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner'),(org,g,manager,'Manager');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,g,applicant,owner_id);
 form:=jsonb_build_object('title','Choose category','instructions','Select category before proceeding','fields',jsonb_build_array(jsonb_build_object('id',field_id,'type','select','label','Category','description','Choose applicable category','required',true,'options',jsonb_build_array(jsonb_build_object('id',opt1,'label','New application'),jsonb_build_object('id',opt2,'label','Renewal')))));
 file_form:=jsonb_build_object('title','Supporting proof','instructions','Prepare proof','fields',jsonb_build_array(jsonb_build_object('id',file_id,'type','attachment','label','Identity proof','description','Upload a valid identification document','required',true,'minFiles',1,'maxFiles',5,'maxBytes',10000000,'allowedMimeTypes',jsonb_build_array('application/pdf'))));
 definition:=jsonb_build_object('title','Guided process','steps',jsonb_build_array(
 jsonb_build_object('id',s1,'title','Registration','allowAdditional',true,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'definition',file_form)),'routes',jsonb_build_array(jsonb_build_object('id',r1,'kind','next_step','targetStepId',s2),jsonb_build_object('id',r2,'kind','next_step','targetStepId',s3))),
 jsonb_build_object('id',s2,'title','New assessment','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',r3,'kind','approve'),jsonb_build_object('id',r4,'kind','reject'))),
 jsonb_build_object('id',s3,'title','Renewal proof','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',file_form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',r5,'kind','approve')))));
 guidance:=jsonb_build_object('overview','Prepare before applying','referenceIds','[]'::jsonb,'steps',jsonb_build_array(
 jsonb_build_object('stepId',s1,'instructions','Choose a category','referenceIds','[]'::jsonb,'condition',jsonb_build_object('fieldId',field_id,'choices',jsonb_build_array(jsonb_build_object('optionId',opt1,'routeIds',jsonb_build_array(r1)),jsonb_build_object('optionId',opt2,'routeIds',jsonb_build_array(r2)))),'routes',jsonb_build_array(jsonb_build_object('routeId',r1,'directions','Prepare for assessment','allowDocuments',true),jsonb_build_object('routeId',r2,'directions','Prepare renewal proof','allowDocuments',true))),
 jsonb_build_object('stepId',s2,'instructions','Complete assessment','referenceIds','[]'::jsonb,'condition',jsonb_build_object('fieldId',field_id,'choices',jsonb_build_array(jsonb_build_object('optionId',opt1,'routeIds',jsonb_build_array(r3)),jsonb_build_object('optionId',opt2,'routeIds',jsonb_build_array(r4)))),'routes',jsonb_build_array(jsonb_build_object('routeId',r3,'directions','Claim document','allowDocuments',true),jsonb_build_object('routeId',r4,'directions','Review decision','allowDocuments',true))),
 jsonb_build_object('stepId',s3,'instructions','Prepare proof','referenceIds','[]'::jsonb,'condition',null,'routes',jsonb_build_array(jsonb_build_object('routeId',r5,'directions','','allowDocuments',false)))));
 update tw_identity.data_intake_gate set workflow_publication_enabled=true,workflow_instances_enabled=true,workflow_transitions_enabled=true where singleton;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 begin perform tw_identity.workflow_publish(org,g,1,pub_key,definition,true,guidance);raise exception 'Disabled guidance published';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_guidance_enabled=true where singleton;
 begin perform tw_identity.workflow_publish(org,g,1,pub_key,definition,true,jsonb_set(guidance,'{referenceIds}',jsonb_build_array(gen_random_uuid())));raise exception 'Unverified reference published';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_publish(org,g,1,pub_key,definition,true,jsonb_set(guidance,'{steps,0,condition,choices,1,routeIds}',jsonb_build_array(r1)));raise exception 'Unmapped route published';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_publish(org,g,1,pub_key,definition,true,jsonb_set(guidance,'{steps,0,condition,choices,1,routeIds}',jsonb_build_array(r3)));raise exception 'Foreign route published';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_publish(org,g,1,pub_key,definition,true,jsonb_set(guidance,'{steps,0,condition,choices,1,optionId}',to_jsonb(opt1)));raise exception 'Duplicate option published';exception when invalid_parameter_value then null;end;
 if exists(select 1 from tw_identity.workflow_versions where group_id=g) then raise exception 'Rejected publish left partial version';end if;
 p:=tw_identity.workflow_publish(org,g,1,pub_key,definition,true,guidance);
 if p->>'version' is distinct from '1' or p->>'intakeOpened' is distinct from 'false' then raise exception 'Guided publication receipt mismatch';end if;
 if tw_identity.workflow_publish(org,g,1,pub_key,definition,true,guidance) is distinct from p then raise exception 'Guidance replay changed';end if;
 begin perform tw_identity.workflow_publish(org,g,1,pub_key,definition,true);raise exception 'Old publication signature bypassed guidance';exception when serialization_failure then null;end;
 begin update tw_identity.workflow_versions set guidance_definition=null where group_id=g;raise exception 'Sealed guidance changed';exception when insufficient_privilege then null;end;
 update tw_identity.groups set status='active' where id=g;
 insert into tw_identity.workflow_admissions values(org,g,1);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',outsider,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 begin perform tw_identity.workflow_group_guide(org,g,1);raise exception 'Ineligible guide read';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 q:=tw_identity.workflow_group_guide(org,g,1);
 if q->>'overview' is distinct from 'Prepare before applying' or jsonb_array_length(q->'steps')<>3
 or q#>>'{steps,0,conditionOptions,0,label}' is distinct from 'New application'
 or q#>>'{steps,0,additionalTemplates,0,when}' is distinct from 'if_requested'
 or q#>>'{steps,2,primaryRequirements,0,label}' is distinct from 'Identity proof'
 or q#>>'{steps,2,primaryRequirements,0,maxBytes}' is distinct from '10000000'
 then raise exception 'Guide projection lost canonical requirements or choices';end if;
 if exists(select 1 from tw_identity.workflow_applications where applicant_id=applicant) then raise exception 'Guide created application';end if;
 update tw_identity.data_intake_gate set workflow_guidance_enabled=false where singleton;
 begin perform tw_identity.workflow_start(org,g,1,app_key);raise exception 'Disabled guided start';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_guidance_enabled=true where singleton;
 p:=tw_identity.workflow_start(org,g,1,app_key);
 journey:=(p->>'applicationId')::uuid;visit:=(p->>'visitId')::uuid;step_instance:=(p->>'stepInstanceId')::uuid;unit_id:=(p->>'submissionId')::uuid;
 p:=tw_identity.workflow_save_submission(org,g,journey,visit,step_instance,unit_id,1,1,jsonb_build_object(field_id::text,opt1),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 q:=tw_identity.workflow_available_routes(org,g,journey,visit,step_instance);
 if q->>'ready' is distinct from 'false' or jsonb_array_length(q->'routes')<>0 then raise exception 'Unaccepted choice exposes routes';end if;
 p:=tw_identity.workflow_accept_submission(org,g,journey,visit,step_instance,unit_id,2,2);
 vr:=(p->>'visitRevision')::integer;sr:=(p->>'stepRevision')::integer;
 q:=tw_identity.workflow_available_routes(org,g,journey,visit,step_instance);
 if q->>'ready' is distinct from 'true' or jsonb_array_length(q->'routes')<>1 or q#>>'{routes,0,routeId}' is distinct from r1::text or q#>>'{routes,0,defaultDirections}' is distinct from 'Prepare for assessment' or q#>>'{routes,0,allowDocuments}' is distinct from 'true' or q->>'outcomeDocumentsAvailable' is distinct from 'false' or q->>'outcomeDirectionsAvailable' is distinct from 'false' then raise exception 'Wrong permitted route';end if;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r2,vr,sr,transition_key,false);raise exception 'Direct conditional bypass';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_guidance_enabled=false where singleton;
 begin perform tw_identity.workflow_available_routes(org,g,journey,visit,step_instance);raise exception 'Disabled guided preview';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r1,vr,sr,transition_key,false);raise exception 'Disabled condition bypass';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_guidance_enabled=true where singleton;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r1,vr,sr,transition_key,false,'default',null);raise exception 'Disabled directions accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_outcome_directions_enabled=true,workflow_history_enabled=true,workflow_chat_enabled=true where singleton;
 q:=tw_identity.workflow_available_routes(org,g,journey,visit,step_instance);
 if q->>'outcomeDirectionsAvailable' is distinct from 'true' or q->>'outcomeDocumentsAvailable' is distinct from 'false' then raise exception 'Outcome capability preview wrong';end if;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r1,vr,sr,transition_key,false,'custom','   ');raise exception 'Blank custom directions accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r1,vr,sr,transition_key,false,'none','Unexpected');raise exception 'Invalid direction mode accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r2,vr,sr,transition_key,false,'custom','Bypass');raise exception 'Directions bypassed condition';exception when insufficient_privilege then null;end;
 if exists(select 1 from tw_identity.workflow_chat_entries where visit_id=visit and outcome_directions is not null) then raise exception 'Failed transition published directions';end if;
 p:=tw_identity.workflow_transition(org,g,journey,visit,step_instance,r1,vr,sr,transition_key,false,'default',null);
 if not exists(select 1 from tw_identity.workflow_transition_receipts t join tw_identity.workflow_chat_entries e on (e.visit_id,e.step_instance_id,e.id)=(t.visit_id,t.step_instance_id,t.outcome_event_id) where t.visit_id=visit and t.request_key=transition_key and t.direction_mode='default' and e.kind='step_changed' and e.outcome_directions='Prepare for assessment') then raise exception 'Default directions not linked to source event';end if;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r1,vr,sr,transition_key,false,'custom','Changed');raise exception 'Changed direction replay accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r1,vr,sr,transition_key,false);raise exception 'Legacy replay dropped directions';exception when serialization_failure then null;end;

 if p->>'outcome' is distinct from 'next_step' or not exists(select 1 from tw_identity.workflow_step_instances where id=(p#>>'{next,stepInstanceId}')::uuid and step_id=s2) then raise exception 'Wrong conditional destination';end if;
 if tw_identity.workflow_transition(org,g,journey,visit,step_instance,r1,vr,sr,transition_key,false,'default',null) is distinct from p then raise exception 'Conditional transition replay changed';end if;
 step_instance:=(p#>>'{next,stepInstanceId}')::uuid;unit_id:=(p#>>'{next,submissionId}')::uuid;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 p:=tw_identity.workflow_save_submission(org,g,journey,visit,step_instance,unit_id,(p->>'visitRevision')::integer,1,jsonb_build_object(field_id::text,opt2),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 p:=tw_identity.workflow_accept_submission(org,g,journey,visit,step_instance,unit_id,(p->>'visitRevision')::integer,2);
 vr:=(p->>'visitRevision')::integer;sr:=(p->>'stepRevision')::integer;
 q:=tw_identity.workflow_available_routes(org,g,journey,visit,step_instance);
 if jsonb_array_length(q->'routes')<>1 or q#>>'{routes,0,routeId}' is distinct from r4::text then raise exception 'Second-step condition incorrect';end if;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,r3,vr,sr,gen_random_uuid(),false);raise exception 'Conditional approval bypass';exception when insufficient_privilege then null;end;
 p:=tw_identity.workflow_transition(org,g,journey,visit,step_instance,r4,vr,sr,gen_random_uuid(),false,'custom','Please review the decision instructions.');
 if p->>'visitState' is distinct from 'rejected' then raise exception 'Second-step outcome mismatch';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 q:=tw_identity.workflow_chat_page(org,g,journey,visit,'applicant',null,50);
 if q->>'canSend' is distinct from 'false' or q#>>'{items,0,directions}' is distinct from 'Please review the decision instructions.'
 or (select count(*) from jsonb_array_elements(q->'items') x where x.value->>'directions'='Prepare for assessment')<>1
 then raise exception 'Historical outcome directions unavailable or duplicated';end if;
 begin update tw_identity.workflow_chat_entries set outcome_directions='Changed' where visit_id=visit and outcome_directions is not null;raise exception 'Published directions changed';exception when insufficient_privilege then null;end;
end $$;
rollback;
