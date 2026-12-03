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
 form jsonb;definition jsonb;guidance jsonb;legacy_guidance jsonb;conditions jsonb;changed jsonb;primary_cfg jsonb;additional_cfg jsonb;rule jsonb;p jsonb;q jsonb;bad jsonb;role_name text;journey uuid;w tw_identity.workflow_versions%rowtype;file_id uuid:=gen_random_uuid();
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
 -- Add a real conditional attachment policy to the published primary form.
 form:=jsonb_set(form,'{fields}',(form->'fields')||jsonb_build_array(jsonb_build_object('id',file_id,'type','attachment','label','Supporting document','description','','required',true,'minFiles',1,'maxFiles',2,'maxBytes',null,'allowedMimeTypes',jsonb_build_array('application/pdf'))));
 definition:=jsonb_set(definition,'{steps,0,primary,definition}',form);
 primary_cfg:=jsonb_set(primary_cfg,'{visibility}',(primary_cfg->'visibility')||jsonb_build_array(jsonb_build_object('fieldId',file_id,'when',rule)));
 conditions:=jsonb_set(conditions,'{steps,0,primary,conditions}',primary_cfg);
 update tw_identity.data_intake_gate set workflow_publication_enabled=true,workflow_guidance_enabled=true,workflow_instances_enabled=true,workflow_advanced_publication_enabled=true where singleton;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_publish(org,g,1,pub_key,definition,true,guidance,conditions);
 select * into strict w from tw_identity.workflow_versions where org_id=org and group_id=g and version=1;
 p:=tw_identity.workflow_conditional_guide(w);
 if p is distinct from jsonb_build_object('kind','conditional','organizationId',org,'groupId',g,'version',1,'definition',definition,'guidance',guidance,'conditions',conditions)
 then raise exception 'Conditional guide payload mismatch';end if;
 -- Forged composite content must not replace the canonical sealed version.
 w.publication_definition:='{}'::jsonb;w.advanced_conditions:='{}'::jsonb;
 if tw_identity.workflow_conditional_guide(w) is distinct from p then raise exception 'Caller replaced published guide';end if;
 changed:=jsonb_set(conditions,'{steps,0,primary,conditions,routes,0,when,rules,1,value}','200'::jsonb);
 perform tw_identity.workflow_publish(org,g,2,next_key,definition,true,null::jsonb,changed);
 select * into strict w from tw_identity.workflow_versions where org_id=org and group_id=g and version=2;
 q:=tw_identity.workflow_conditional_guide(w);
 if q->'conditions' is distinct from changed or q->'guidance' is distinct from 'null'::jsonb or q->>'version' is distinct from '2' then raise exception 'Version two guide mismatch';end if;
 select * into strict w from tw_identity.workflow_versions where org_id=org and group_id=g and version=1;
 if tw_identity.workflow_conditional_guide(w) is distinct from p then raise exception 'Prior guide changed';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_conditional_guide(tw_identity.workflow_versions)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_group_guide(uuid,uuid,integer)','EXECUTE') then raise exception 'Conditional guide exposed';end if;
 end loop;
 update tw_identity.groups set status='active' where id=g;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin perform tw_identity.workflow_group_guide(org,g,1);raise exception 'Unadmitted advanced guide exposed';exception when insufficient_privilege then null;end;
 begin insert into tw_identity.workflow_admissions values(org,g,1);raise exception 'Advanced guide enabled admission';exception when insufficient_privilege then null;end;
 if exists(select 1 from tw_identity.workflow_applications where org_id=org) or exists(select 1 from tw_identity.workflow_visits where org_id=org) then raise exception 'Guide created application';end if;
end $$;
rollback;
