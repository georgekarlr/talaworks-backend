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
 applicant uuid:='00000000-0000-4000-8000-000000000002';manager uuid:='00000000-0000-4000-8000-000000000003';
 s1 uuid:=gen_random_uuid();primary_id uuid:=gen_random_uuid();additional_id uuid:=gen_random_uuid();
 category uuid:=gen_random_uuid();amount uuid:=gen_random_uuid();details uuid:=gen_random_uuid();opt1 uuid:=gen_random_uuid();opt2 uuid:=gen_random_uuid();
 r1 uuid:=gen_random_uuid();r2 uuid:=gen_random_uuid();pub_key uuid:=gen_random_uuid();next_key uuid:=gen_random_uuid();
 form jsonb;definition jsonb;guidance jsonb;legacy_guidance jsonb;conditions jsonb;changed jsonb;primary_cfg jsonb;additional_cfg jsonb;rule jsonb;p jsonb;q jsonb;bad jsonb;role_name text;journey uuid;v tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;visit_id_var uuid;step_instance uuid;primary_unit uuid;extra_unit uuid;basic jsonb;expanded jsonb;expected jsonb;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_advanced_publication_enabled) then raise exception 'Advanced publication unexpectedly enabled';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb,jsonb)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_validate_advanced_publication(uuid,uuid,integer,jsonb)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_guard_advanced_admission()','EXECUTE')
  then raise exception 'Advanced publication exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Guidance fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true),(org,manager,false);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Guided registration',owner_id,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner'),(org,g,manager,'Manager');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,g,applicant,owner_id);
 form:=jsonb_build_object('title','Application','instructions','','fields',jsonb_build_array(
 jsonb_build_object('id',category,'type','select','label','Category','description','','required',true,'options',jsonb_build_array(jsonb_build_object('id',opt1,'label','Standard'),jsonb_build_object('id',opt2,'label','Special'))),
 jsonb_build_object('id',amount,'type','number','label','Amount','description','','required',true),
 jsonb_build_object('id',details,'type','short_text','label','Details','description','','required',true)));
 definition:=jsonb_build_object('title','Advanced fixture','steps',jsonb_build_array(jsonb_build_object('id',s1,'title','Assessment','allowAdditional',true,
 'primary',jsonb_build_object('id',primary_id,'definition',form),'additional',jsonb_build_array(jsonb_build_object('id',additional_id,'definition',form)),
 'routes',jsonb_build_array(jsonb_build_object('id',r1,'kind','approve'),jsonb_build_object('id',r2,'kind','reject')))));
 guidance:=jsonb_build_object('overview','Prepare before applying','referenceIds','[]'::jsonb,'steps',jsonb_build_array(jsonb_build_object('stepId',s1,'instructions','Prepare','referenceIds','[]'::jsonb,'condition',null,
 'routes',jsonb_build_array(jsonb_build_object('routeId',r1,'directions','Approved','allowDocuments',false),jsonb_build_object('routeId',r2,'directions','Review decision','allowDocuments',false)))));
 legacy_guidance:=jsonb_set(guidance,'{steps,0,condition}',jsonb_build_object('fieldId',category,'choices',jsonb_build_array(jsonb_build_object('optionId',opt1,'routeIds',jsonb_build_array(r1)),jsonb_build_object('optionId',opt2,'routeIds',jsonb_build_array(r2)))));
 rule:=jsonb_build_object('kind','all','rules',jsonb_build_array(jsonb_build_object('kind','compare','fieldId',category,'op','eq','value',opt2),jsonb_build_object('kind','compare','fieldId',amount,'op','gte','value',100)));
 primary_cfg:=jsonb_build_object('visibility',jsonb_build_array(jsonb_build_object('fieldId',details,'when',rule)),'routes',jsonb_build_array(jsonb_build_object('routeId',r1,'when',rule)),'fallbackRouteIds',jsonb_build_array(r2));
 additional_cfg:=jsonb_build_object('visibility',jsonb_build_array(jsonb_build_object('fieldId',details,'when',rule)),'routes','[]'::jsonb,'fallbackRouteIds','[]'::jsonb);
 conditions:=jsonb_build_object('steps',jsonb_build_array(jsonb_build_object('stepId',s1,'primary',jsonb_build_object('templateId',primary_id,'conditions',primary_cfg),'additional',jsonb_build_array(jsonb_build_object('templateId',additional_id,'conditions',additional_cfg)))));
 -- Additional template deliberately has different visibility.
 additional_cfg:=jsonb_set(additional_cfg,'{visibility,0,when}',jsonb_build_object('kind','compare','fieldId',amount,'op','lt','value',100));
 conditions:=jsonb_set(conditions,'{steps,0,additional,0,conditions}',additional_cfg);
 update tw_identity.data_intake_gate set workflow_publication_enabled=true,workflow_guidance_enabled=true,workflow_instances_enabled=true,workflow_advanced_publication_enabled=true,workflow_history_enabled=true where singleton;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_publish(org,g,1,pub_key,definition,true,guidance,conditions);
 update tw_identity.groups set status='active' where id=g;
 insert into tw_identity.workflow_applications(org_id,applicant_id,creation_key) values(org,applicant,gen_random_uuid()) returning id into journey;
 begin insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(org,journey,g,1,1);raise exception 'Advanced admission bypass';exception when insufficient_privilege then null;end;
 -- Rollback-only disposable fixture: temporarily suspend only the version
 -- guard to seed a synthetic visit, then restore BEFORE exercising commands.
 alter table tw_identity.workflow_visits disable trigger workflow_visit_version_guard;
 insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(org,journey,g,1,1) returning * into v;
 alter table tw_identity.workflow_visits enable trigger workflow_visit_version_guard;
 u:=tw_identity.workflow_open_step(v,s1,1);primary_unit:=u.id;visit_id_var:=v.id;step_instance:=u.step_instance_id;
 basic:=jsonb_build_object(category::text,opt1,amount::text,99);
 expanded:=jsonb_build_object(category::text,opt2,amount::text,100);
 expected:=jsonb_build_object('visibleFieldIds',jsonb_build_array(category,amount),'hiddenFieldIds',jsonb_build_array(details));
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin perform tw_identity.workflow_save_submission(org,g,journey,visit_id_var,step_instance,primary_unit,1,1,expanded,true);raise exception 'Visible required answer omitted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_save_submission(org,g,journey,visit_id_var,step_instance,primary_unit,1,1,basic||jsonb_build_object(details::text,'stale'),false);raise exception 'Hidden draft answer accepted';exception when invalid_parameter_value then null;end;
 p:=tw_identity.workflow_save_submission(org,g,journey,visit_id_var,step_instance,primary_unit,1,1,basic,false);
 if p->>'submissionState' is distinct from 'draft' or exists(select 1 from tw_identity.workflow_submission_units where id=primary_unit and submitted_visibility is not null) then raise exception 'Draft visibility sealed';end if;
 q:=tw_identity.workflow_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'applicant');
 if q->'form' is distinct from form or q->'answers' is distinct from basic or q->'conditional' is distinct from jsonb_build_object('visibilityRules',primary_cfg->'visibility','fieldVisibility',expected) then raise exception 'Applicant draft projection mismatch';end if;
 if tw_identity.workflow_history_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'applicant') is distinct from q then raise exception 'Applicant draft history mismatch';end if;
 -- Publish a replacement with a new title and a different visibility rule.
 -- Version two requires details for this draft's amount, version one does not.
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 update tw_identity.groups set status='paused' where id=g;
 perform tw_identity.workflow_publish(org,g,2,gen_random_uuid(),
  jsonb_set(definition,'{steps,0,primary,definition,title}','"Revised application"'),true,guidance,
  jsonb_set(conditions,'{steps,0,primary,conditions,visibility}',additional_cfg->'visibility'));
 if not exists(select 1 from tw_identity.workflow_versions where org_id=org and group_id=g and version=2 and sealed_at is not null
  and advanced_conditions#>'{steps,0,primary,conditions,visibility}'=additional_cfg->'visibility')
 then raise exception 'Replacement not sealed';end if;
 update tw_identity.groups set status='active' where id=g;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 if tw_identity.workflow_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'applicant') is distinct from q
 then raise exception 'Republishing changed an existing draft';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 q:=tw_identity.workflow_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'staff');
 if q->'answers' is distinct from 'null'::jsonb or q->'conditional' is distinct from jsonb_build_object('visibilityRules',primary_cfg->'visibility','fieldVisibility',null) then raise exception 'Staff draft visibility leak';end if;
 if tw_identity.workflow_history_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'staff') is distinct from q then raise exception 'Staff draft history leak';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin update tw_identity.workflow_submission_units set submitted_visibility=expected where id=primary_unit;raise exception 'Fabricated draft snapshot accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_save_submission(org,g,journey,visit_id_var,step_instance,primary_unit,1,1,basic,true);raise exception 'Stale submission accepted';exception when serialization_failure then null;end;
 p:=tw_identity.workflow_save_submission(org,g,journey,visit_id_var,step_instance,primary_unit,2,2,basic,true);
 if p->>'submissionState' is distinct from 'submitted' or not exists(select 1 from tw_identity.workflow_submission_units where id=primary_unit and submitted_visibility=expected and answers=basic) then raise exception 'Primary snapshot mismatch';end if;
 begin update tw_identity.workflow_submission_units set submitted_visibility=null where id=primary_unit;raise exception 'Snapshot removal accepted';exception when insufficient_privilege then null;end;
 begin update tw_identity.workflow_submission_units set answers=expanded where id=primary_unit;raise exception 'Submitted answer mutation accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 p:=tw_identity.workflow_accept_submission(org,g,journey,visit_id_var,step_instance,primary_unit,3,3);
 if not exists(select 1 from tw_identity.workflow_submission_units where id=primary_unit and state='accepted' and submitted_visibility=expected) then raise exception 'Acceptance changed snapshot';end if;
 q:=tw_identity.workflow_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'staff');
 if q->'answers' is distinct from basic or q->'conditional' is distinct from jsonb_build_object('visibilityRules',primary_cfg->'visibility','fieldVisibility',expected) then raise exception 'Accepted projection mismatch';end if;
 if tw_identity.workflow_history_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'staff') is distinct from q then raise exception 'Accepted history mismatch';end if;
 begin perform tw_identity.workflow_unit_detail(org,g,journey,visit_id_var,gen_random_uuid(),primary_unit,'staff');raise exception 'Wrong step detail accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_history_unit_detail(org,g,journey,visit_id_var,step_instance,gen_random_uuid(),'staff');raise exception 'Wrong history unit accepted';exception when insufficient_privilege then null;end;
 -- Advanced route gate remains off in this read fixture.
 p:=tw_identity.workflow_request_additional(org,g,journey,visit_id_var,step_instance,4,additional_id,gen_random_uuid(),true,'Additional proof');
 extra_unit:=(p->>'submissionId')::uuid;
 if tw_identity.workflow_step_ready(visit_id_var,step_instance) is distinct from false then raise exception 'Required request did not block advancement';end if;
 q:=tw_identity.workflow_unit_detail(org,g,journey,visit_id_var,step_instance,extra_unit,'staff');
 if q->'answers' is distinct from 'null'::jsonb or q->'conditional' is distinct from jsonb_build_object('visibilityRules',additional_cfg->'visibility','fieldVisibility',null) then raise exception 'Staff saw draft visibility or wrong additional rules';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin perform tw_identity.workflow_save_submission(org,g,journey,visit_id_var,step_instance,extra_unit,5,1,basic,true);raise exception 'Independent additional required condition ignored';exception when invalid_parameter_value then null;end;
 p:=tw_identity.workflow_save_submission(org,g,journey,visit_id_var,step_instance,extra_unit,5,1,basic||jsonb_build_object(details::text,'Additional details'),true);
 if not exists(select 1 from tw_identity.workflow_submission_units where id=extra_unit and submitted_visibility=jsonb_build_object('visibleFieldIds',jsonb_build_array(category,amount,details),'hiddenFieldIds','[]'::jsonb)) then raise exception 'Additional snapshot mismatch';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 perform tw_identity.workflow_accept_submission(org,g,journey,visit_id_var,step_instance,extra_unit,6,2);
 if tw_identity.workflow_step_ready(visit_id_var,step_instance) is distinct from true then raise exception 'Accepted requirements still block advancement';end if;
 q:=tw_identity.workflow_history_unit_detail(org,g,journey,visit_id_var,step_instance,extra_unit,'staff');
 if q->'conditional' is distinct from jsonb_build_object('visibilityRules',additional_cfg->'visibility','fieldVisibility',jsonb_build_object('visibleFieldIds',jsonb_build_array(category,amount,details),'hiddenFieldIds','[]'::jsonb)) then raise exception 'Additional accepted projection mismatch';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 update tw_identity.data_intake_gate set workflow_owner_deletion_enabled=true where singleton;
 perform tw_identity.workflow_request_owner_deletion(org,g,visit_id_var,7,gen_random_uuid(),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform tw_identity.workflow_history_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'staff');raise exception 'Frozen conditional history readable';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin perform tw_identity.workflow_unit_detail(org,g,journey,visit_id_var,step_instance,primary_unit,'applicant');raise exception 'Frozen conditional detail readable';exception when insufficient_privilege then null;end;
 if (select count(*) from tw_identity.workflow_chat_entries where visit_id=visit_id_var and kind='submission_received')<>2 or (select count(*) from tw_identity.workflow_chat_entries where visit_id=visit_id_var and kind='submission_accepted')<>2 then raise exception 'Official event mismatch';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_unit_conditional_projection(tw_identity.workflow_submission_units,text)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_history_unit_detail(uuid,uuid,uuid,uuid,uuid,uuid,text)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_unit_detail(uuid,uuid,uuid,uuid,uuid,uuid,text)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_unit_condition_context(tw_identity.workflow_submission_units)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_unit_visibility(tw_identity.workflow_submission_units,jsonb,boolean)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_save_submission(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,jsonb,boolean)','EXECUTE') then raise exception 'Conditional unit function exposed';end if;
 end loop;
end $$;
rollback;
