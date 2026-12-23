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
declare org uuid:='20000000-0000-4000-8000-000000000001';g uuid:=gen_random_uuid();other uuid:=gen_random_uuid();
 owner_id uuid:='00000000-0000-4000-8000-000000000001';applicant uuid:='00000000-0000-4000-8000-000000000002';
 manager uuid:='00000000-0000-4000-8000-000000000003';stranger uuid:='00000000-0000-4000-8000-000000000004';
 step_id uuid:=gen_random_uuid();form_id uuid:=gen_random_uuid();extra_id uuid:=gen_random_uuid();field_id uuid:=gen_random_uuid();creation uuid:=gen_random_uuid();
 required_key uuid:=gen_random_uuid();optional_key uuid:=gen_random_uuid();journey uuid;visit uuid;step_instance uuid;primary_unit uuid;required_unit uuid;optional_unit uuid;
 form jsonb;attachment_form jsonb;definition jsonb;answers jsonb;p jsonb;q jsonb;vr integer;ur integer;role_name text;
 second_step uuid:=gen_random_uuid();target_step uuid:=gen_random_uuid();next_route uuid:=gen_random_uuid();group_route uuid:=gen_random_uuid();approve_route uuid:=gen_random_uuid();reject_route uuid:=gen_random_uuid();
 next_key uuid:=gen_random_uuid();group_key uuid:=gen_random_uuid();done_key uuid:=gen_random_uuid();second_instance uuid;second_unit uuid;dest_visit uuid;dest_instance uuid;dest_unit uuid;submitted_optional uuid;sr integer;target_definition jsonb;
begin
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_transition(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,uuid,boolean)','EXECUTE') or has_table_privilege(role_name,'tw_identity.workflow_transition_receipts','SELECT,INSERT,UPDATE,DELETE') or has_table_privilege(role_name,'tw_identity.workflow_optional_closures','SELECT,INSERT,UPDATE,DELETE')
  or has_function_privilege(role_name,'tw_identity.workflow_start(uuid,uuid,integer,uuid)','EXECUTE')
  or has_function_privilege(role_name,'tw_identity.workflow_save_submission(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,jsonb,boolean)','EXECUTE')
  or has_function_privilege(role_name,'tw_identity.workflow_request_additional(uuid,uuid,uuid,uuid,uuid,integer,uuid,uuid,boolean,text)','EXECUTE')
  or has_function_privilege(role_name,'tw_identity.workflow_unit_detail(uuid,uuid,uuid,uuid,uuid,uuid,text)','EXECUTE')
  or has_table_privilege(role_name,'tw_identity.workflow_admissions','SELECT,INSERT,UPDATE,DELETE') then raise exception 'Lifecycle exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Lifecycle fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true),(org,manager,false),(org,stranger,false);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Registration',owner_id,'paused'),(other,org,'Other group',stranger,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner'),(org,g,manager,'Manager'),(org,g,stranger,'Viewer'),(org,other,stranger,'Owner');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'open_authenticated'),(org,other,'allowlist');
 form:=jsonb_build_object('title','Details','instructions','','fields',jsonb_build_array(jsonb_build_object('id',field_id,'type','short_text','label','Details','description','','required',true)));
 answers:=jsonb_build_object(field_id::text,'Example answer');
 attachment_form:=jsonb_set(form,'{fields}',jsonb_build_array(jsonb_build_object('id',field_id,'type','attachment','label','Proof','description','Upload proof','required',false,'minFiles',0,'maxFiles',null,'maxBytes',null,'allowedMimeTypes',jsonb_build_array('application/pdf'))));
 perform tw_identity.workflow_validate_answers(attachment_form,'{}',false);
 begin perform tw_identity.workflow_validate_answers(attachment_form,'{}',true);raise exception 'Attachment bypass accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_validate_answers(form,'{}',true);raise exception 'Required answer skipped';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_validate_answers(form,jsonb_build_object('unexpected','answer'),false);raise exception 'Unknown field accepted';exception when invalid_parameter_value then null;end;
 target_definition:=jsonb_build_object('title','Destination','steps',jsonb_build_array(jsonb_build_object('id',target_step,'title','Destination step','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',approve_route,'kind','approve'),jsonb_build_object('id',reject_route,'kind','reject')))));
 definition:=jsonb_build_object('title','Lifecycle','steps',jsonb_build_array(
 jsonb_build_object('id',step_id,'title','First step','allowAdditional',true,'primary',jsonb_build_object('id',form_id,'definition',form),'additional',jsonb_build_array(jsonb_build_object('id',extra_id,'definition',form)),'routes',jsonb_build_array(jsonb_build_object('id',next_route,'kind','next_step','targetStepId',second_step))),
 jsonb_build_object('id',second_step,'title','Second step','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',group_route,'kind','next_group','targetGroupId',other,'targetVersion',1,'targetStepId',target_step)))));
 update tw_identity.data_intake_gate set workflow_publication_enabled=true where singleton;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',stranger,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 perform tw_identity.workflow_publish(org,other,1,gen_random_uuid(),target_definition,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_publish(org,g,1,gen_random_uuid(),definition,true);
 update tw_identity.groups set status='active' where id=g;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin perform tw_identity.workflow_start(org,g,1,creation);raise exception 'Default-off start accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_instances_enabled=true where singleton;
 begin perform tw_identity.workflow_start(org,g,1,creation);raise exception 'Unadmitted start accepted';exception when insufficient_privilege then null;end;
 insert into tw_identity.workflow_admissions values(org,g,1);
 p:=tw_identity.workflow_start(org,g,1,creation);
 journey:=(p->>'applicationId')::uuid;visit:=(p->>'visitId')::uuid;step_instance:=(p->>'stepInstanceId')::uuid;primary_unit:=(p->>'submissionId')::uuid;
 if p->>'submissionState' is distinct from 'awaiting_submission' or p->>'stepState' is distinct from 'awaiting_submission' then raise exception 'Start state wrong';end if;
 if tw_identity.workflow_start(org,g,1,creation) is distinct from p then raise exception 'Start replay duplicate';end if;
 begin perform tw_identity.workflow_start(org,g,1,gen_random_uuid());raise exception 'Repeat application allowed';exception when serialization_failure then null;end;
 p:=tw_identity.workflow_save_submission(org,g,journey,visit,step_instance,primary_unit,1,1,answers,false);
 if p->>'submissionState' is distinct from 'draft' or p->>'visitRevision' is distinct from '2' then raise exception 'Draft not saved';end if;
 begin perform tw_identity.workflow_save_submission(org,g,journey,visit,step_instance,primary_unit,1,1,answers,true);raise exception 'Stale save accepted';exception when serialization_failure then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 q:=tw_identity.workflow_unit_detail(org,g,journey,visit,step_instance,primary_unit,'staff');
 if q->'answers' is distinct from 'null'::jsonb then raise exception 'Staff saw unsubmitted draft';end if;
 begin perform tw_identity.workflow_request_additional(org,g,journey,visit,step_instance,2,extra_id,required_key,true,'Additional proof');raise exception 'Premature request accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 p:=tw_identity.workflow_save_submission(org,g,journey,visit,step_instance,primary_unit,2,2,answers,true);
 if p->>'stepState' is distinct from 'in_review' or p->>'submissionState' is distinct from 'submitted' then raise exception 'Submit state wrong';end if;
 begin update tw_identity.workflow_submission_units set answers='{}' where id=primary_unit;raise exception 'Submitted snapshot editable';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_request_additional(org,g,journey,visit,step_instance,3,extra_id,required_key,true,'Additional proof');raise exception 'Applicant requested own additional';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',stranger,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 begin perform tw_identity.workflow_accept_submission(org,g,journey,visit,step_instance,primary_unit,3,3);raise exception 'Viewer accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 p:=tw_identity.workflow_accept_submission(org,g,journey,visit,step_instance,primary_unit,3,3);
 if not tw_identity.workflow_step_ready(visit,step_instance) then raise exception 'Accepted primary not ready';end if;
 p:=tw_identity.workflow_request_additional(org,g,journey,visit,step_instance,4,extra_id,optional_key,false,'Optional details');
 optional_unit:=(p->>'submissionId')::uuid;
 if not tw_identity.workflow_step_ready(visit,step_instance) then raise exception 'Optional request blocks';end if;
 p:=tw_identity.workflow_request_additional(org,g,journey,visit,step_instance,5,extra_id,required_key,true,'Required details');
 required_unit:=(p->>'submissionId')::uuid;
 if tw_identity.workflow_step_ready(visit,step_instance) then raise exception 'Required request did not block';end if;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,next_route,6,(p->>'stepRevision')::integer,next_key,true);raise exception 'Disabled transition accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_transitions_enabled=true where singleton;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,next_route,6,(p->>'stepRevision')::integer,next_key,true);raise exception 'Required request skipped';exception when insufficient_privilege then null;end;
 if tw_identity.workflow_request_additional(org,g,journey,visit,step_instance,5,extra_id,required_key,true,'Required details') is distinct from p then raise exception 'Request replay differs';end if;
 begin perform tw_identity.workflow_request_additional(org,g,journey,visit,step_instance,5,extra_id,required_key,false,'Changed');raise exception 'Conflicting request replay accepted';exception when serialization_failure then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 p:=tw_identity.workflow_save_submission(org,g,journey,visit,step_instance,required_unit,6,1,answers,true);
 if tw_identity.workflow_step_ready(visit,step_instance) then raise exception 'Unreviewed required request accepted';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 p:=tw_identity.workflow_accept_submission(org,g,journey,visit,step_instance,required_unit,7,2);
 if not tw_identity.workflow_step_ready(visit,step_instance) then raise exception 'Required request acceptance missing';end if;
 if (select count(*) from tw_identity.workflow_chat_entries where visit_id=visit and kind='submission_requested')<>2 or (select count(*) from tw_identity.workflow_chat_entries where visit_id=visit and kind='submission_received')<>2 or (select count(*) from tw_identity.workflow_chat_entries where visit_id=visit and kind='submission_accepted')<>2 then raise exception 'Missing or duplicated official events';end if;
 if (select state from tw_identity.workflow_submission_units where id=optional_unit)<>'awaiting_submission' then raise exception 'Optional request unexpectedly mutated';end if;
 -- Add another optional unit, this time submitted but not accepted. Both
 -- optional requests must be explicitly closed; submitted content survives.
 p:=tw_identity.workflow_request_additional(org,g,journey,visit,step_instance,8,extra_id,gen_random_uuid(),false,'Optional submitted details');
 submitted_optional:=(p->>'submissionId')::uuid;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 p:=tw_identity.workflow_save_submission(org,g,journey,visit,step_instance,submitted_optional,9,1,answers,true);
 vr:=(p->>'visitRevision')::integer;sr:=(p->>'stepRevision')::integer;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,next_route,vr,sr,next_key,true);raise exception 'Applicant transitioned';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,next_route,vr-1,sr,next_key,true);raise exception 'Stale transition accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,step_instance,next_route,vr,sr,next_key,false);raise exception 'Implicit optional closure';exception when invalid_parameter_value then null;end;
 p:=tw_identity.workflow_transition(org,g,journey,visit,step_instance,next_route,vr,sr,next_key,true);
 if p->>'outcome' is distinct from 'next_step' or p->>'optionalClosed' is distinct from '2' or p->'next'->>'stepState' is distinct from 'awaiting_submission' then raise exception 'Next step receipt mismatch';end if;
 if tw_identity.workflow_transition(org,g,journey,visit,step_instance,next_route,vr,sr,next_key,true) is distinct from p then raise exception 'Transition replay changed';end if;
 if (select count(*) from tw_identity.workflow_optional_closures where visit_id=visit)<>2
 or (select state from tw_identity.workflow_submission_units where id=optional_unit)<>'cancelled'
 or not exists(select 1 from tw_identity.workflow_submission_units where id=submitted_optional and state='submitted' and submitted_at is not null and workflow_submission_units.answers=jsonb_build_object(field_id::text,'Example answer')) then raise exception 'Optional disposition lost content';end if;
 if (select count(*) from tw_identity.workflow_step_instances where visit_id=visit and state='awaiting_submission')<>1 then raise exception 'Duplicate next step';end if;
 second_instance:=(p->'next'->>'stepInstanceId')::uuid;second_unit:=(p->'next'->>'submissionId')::uuid;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 p:=tw_identity.workflow_save_submission(org,g,journey,visit,second_instance,second_unit,(p->>'visitRevision')::integer,1,answers,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 p:=tw_identity.workflow_accept_submission(org,g,journey,visit,second_instance,second_unit,(p->>'visitRevision')::integer,2);
 vr:=(p->>'visitRevision')::integer;sr:=(p->>'stepRevision')::integer;
 update tw_identity.groups set status='active' where id=other;
 insert into tw_identity.workflow_admissions values(org,other,1);
 begin perform tw_identity.workflow_transition(org,g,journey,visit,second_instance,group_route,vr,sr,group_key,true);raise exception 'Unaccepted group route used';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',stranger,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 perform tw_identity.workflow_accept_route(org,g,1,second_step,group_route,other,2,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform tw_identity.workflow_transition(org,g,journey,visit,second_instance,group_route,vr,sr,group_key,true);raise exception 'Ineligible applicant transferred';exception when insufficient_privilege then null;end;
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,other,applicant,stranger);
 update tw_identity.group_grants set preset='Processor' where group_id=g and principal_id=manager;
 begin perform tw_identity.workflow_transition(org,g,journey,visit,second_instance,group_route,vr,sr,group_key,true);raise exception 'Processor transferred group';exception when insufficient_privilege then null;end;
 update tw_identity.group_grants set preset='Manager' where group_id=g and principal_id=manager;
 update tw_identity.data_intake_gate set workflow_outcome_directions_enabled=true,workflow_history_enabled=true,workflow_chat_enabled=true where singleton;
 p:=tw_identity.workflow_transition(org,g,journey,visit,second_instance,group_route,vr,sr,group_key,true,'custom','Continue in the assessment group.');
 if not exists(select 1 from tw_identity.workflow_transition_receipts t join tw_identity.workflow_chat_entries e on (e.visit_id,e.step_instance_id,e.id)=(t.visit_id,t.step_instance_id,t.outcome_event_id) where t.visit_id=visit and t.request_key=group_key and e.kind='group_changed' and e.outcome_directions='Continue in the assessment group.') then raise exception 'Transfer directions not linked';end if;
 if p->>'visitState' is distinct from 'transferred' or p->'next' is distinct from 'null'::jsonb then raise exception 'Transfer receipt leaked or wrong';end if;
 if tw_identity.workflow_transition(org,g,journey,visit,second_instance,group_route,vr,sr,group_key,true,'custom','Continue in the assessment group.') is distinct from p then raise exception 'Transfer replay changed';end if;
 select id into strict dest_visit from tw_identity.workflow_visits where application_id=journey and group_id=other and state='active' and visit_number=2;
 if exists(select 1 from tw_identity.workflow_chat_entries where visit_id=dest_visit and outcome_directions is not null) then raise exception 'Source directions copied into destination';end if;
 select id into strict dest_instance from tw_identity.workflow_step_instances dest where dest.visit_id=dest_visit and dest.step_id=target_step;
 select id into strict dest_unit from tw_identity.workflow_submission_units where visit_id=dest_visit and step_instance_id=dest_instance and kind='primary';
 begin perform tw_identity.workflow_unit_detail(org,other,journey,dest_visit,dest_instance,dest_unit,'staff');raise exception 'Source staff saw destination';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 p:=tw_identity.workflow_save_submission(org,other,journey,dest_visit,dest_instance,dest_unit,1,1,answers,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',stranger,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 p:=tw_identity.workflow_accept_submission(org,other,journey,dest_visit,dest_instance,dest_unit,2,2);
 p:=tw_identity.workflow_transition(org,other,journey,dest_visit,dest_instance,approve_route,3,3,done_key,false,'custom','Follow the certificate claiming instructions.');
 if not exists(select 1 from tw_identity.workflow_chat_entries where visit_id=dest_visit and step_instance_id=dest_instance and official_status='approved' and outcome_directions='Follow the certificate claiming instructions.') then raise exception 'Approval directions missing';end if;
 if p->>'visitState' is distinct from 'approved' or p->'next' is distinct from 'null'::jsonb or exists(select 1 from tw_identity.workflow_visits where application_id=journey and state='active') then raise exception 'Approval did not close journey';end if;
 if tw_identity.workflow_transition(org,other,journey,dest_visit,dest_instance,approve_route,3,3,done_key,false,'custom','Follow the certificate claiming instructions.') is distinct from p then raise exception 'Approval replay changed';end if;
 -- Independently exercise rejection of a ready application.
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,other,manager,stranger);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 p:=tw_identity.workflow_start(org,other,1,gen_random_uuid());journey:=(p->>'applicationId')::uuid;dest_visit:=(p->>'visitId')::uuid;dest_instance:=(p->>'stepInstanceId')::uuid;dest_unit:=(p->>'submissionId')::uuid;
 perform tw_identity.workflow_save_submission(org,other,journey,dest_visit,dest_instance,dest_unit,1,1,answers,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',stranger,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 perform tw_identity.workflow_accept_submission(org,other,journey,dest_visit,dest_instance,dest_unit,2,2);
 p:=tw_identity.workflow_transition(org,other,journey,dest_visit,dest_instance,reject_route,3,3,gen_random_uuid(),false);
 if p->>'visitState' is distinct from 'rejected' or p->>'stepState' is distinct from 'rejected' then raise exception 'Rejection state wrong';end if;
 if exists(select 1 from tw_identity.workflow_chat_entries where visit_id=dest_visit and outcome_directions is not null) then raise exception 'Legacy no-directions transition unexpectedly delivered text';end if;
end $$;
rollback;
