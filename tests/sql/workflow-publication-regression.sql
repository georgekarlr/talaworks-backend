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
declare org uuid:='20000000-0000-4000-8000-000000000001';g1 uuid:=gen_random_uuid();g2 uuid:=gen_random_uuid();
 owner1 uuid:='00000000-0000-4000-8000-000000000001';manager uuid:='00000000-0000-4000-8000-000000000003';owner2 uuid:='00000000-0000-4000-8000-000000000004';
 s1 uuid:=gen_random_uuid();s2 uuid:=gen_random_uuid();dst uuid:=gen_random_uuid();route uuid:=gen_random_uuid();
 k1 uuid:=gen_random_uuid();k2 uuid:=gen_random_uuid();f jsonb;t jsonb;source jsonb;target jsonb;p jsonb;q jsonb;role_name text;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_publication_enabled) then raise exception 'Publication enabled by default';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean)','EXECUTE')
  or has_function_privilege(role_name,'tw_identity.workflow_accept_route(uuid,uuid,integer,uuid,uuid,uuid,integer,boolean)','EXECUTE')
  or has_table_privilege(role_name,'tw_identity.workflow_route_acceptances','SELECT,INSERT,UPDATE,DELETE') then raise exception 'Publication grants exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Publication fixture',owner1);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner1,true),(org,manager,false),(org,owner2,true);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g1,org,'Source',owner1,'paused'),(g2,org,'Destination',owner2,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g1,owner1,'Owner'),(org,g1,manager,'Manager'),(org,g2,owner2,'Owner');
 f:=jsonb_build_object('title','Submission','instructions','','fields',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'type','attachment','label','Proof','description','Upload proof','required',true,'minFiles',1,'maxFiles',null,'maxBytes',null,'allowedMimeTypes',jsonb_build_array('application/pdf'))));
 perform tw_identity.workflow_validate_form(f);
 begin perform tw_identity.workflow_validate_form(jsonb_set(f,'{fields,0,minFiles}','0'));raise exception 'Inconsistent required accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_validate_form(jsonb_set(f,'{fields,0,allowedMimeTypes}','["application/pdf","application/pdf"]'));raise exception 'Duplicate format accepted';exception when invalid_parameter_value then null;end;
 t:=jsonb_build_object('id',gen_random_uuid(),'title','Target step','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',f),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'kind','approve')));
 t:=jsonb_set(t,'{id}',to_jsonb(dst));
 target:=jsonb_build_object('title','Destination','steps',jsonb_build_array(t));
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner2,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 begin perform tw_identity.workflow_publish(org,g2,1,k2,target,true);raise exception 'Disabled publish accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_publication_enabled=true where singleton;
 p:=tw_identity.workflow_publish(org,g2,1,k2,target,true);
 if p->>'version' is distinct from '1' or p->>'revision' is distinct from '2' or p->>'intakeOpened' is distinct from 'false' then raise exception 'Destination publication mismatch';end if;
 if tw_identity.workflow_publish(org,g2,1,k2,target,true) is distinct from p then raise exception 'Replay differs';end if;
 begin perform tw_identity.workflow_publish(org,g2,1,k2,jsonb_set(target,'{title}','"Changed"'),true);raise exception 'Changed replay accepted';exception when serialization_failure then null;end;
 source:=jsonb_build_object('title','Source','steps',jsonb_build_array(
 jsonb_build_object('id',s1,'title','Initial','allowAdditional',true,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',f),'additional',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'definition',f)),'routes',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'kind','next_step','targetStepId',s2))),
 jsonb_build_object('id',s2,'title','Assessment','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',f),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',route,'kind','next_group','targetGroupId',g2,'targetVersion',1,'targetStepId',dst)))));
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform tw_identity.workflow_publish(org,g1,1,k1,source,true);raise exception 'Manager published';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner1,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 begin perform tw_identity.workflow_publish(org,g1,1,k1,jsonb_set(source,'{steps,0,routes,0,targetStepId}',to_jsonb(s1)),true);raise exception 'Backward edge accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_publish(org,g1,1,k1,jsonb_set(source,'{steps,1,routes,0,targetVersion}','99'),true);raise exception 'Unknown destination accepted';exception when insufficient_privilege then null;end;
 if exists(select 1 from tw_identity.workflow_versions where group_id=g1) then raise exception 'Failed publish left rows';end if;
 p:=tw_identity.workflow_publish(org,g1,1,k1,source,true);
 if p->>'version' is distinct from '1' or (select status from tw_identity.groups where id=g1)<>'paused' then raise exception 'Unexpected publish result';end if;
 if tw_identity.workflow_route_is_accepted(org,g1,1,s2,route) then raise exception 'Route implicitly accepted';end if;
 begin perform tw_identity.workflow_accept_route(org,g1,1,s2,route,g2,2,true);raise exception 'Source owner accepted destination';exception when insufficient_privilege then null;end;
 begin insert into tw_identity.workflow_steps(org_id,group_id,version,id,position,title) values(org,g1,1,gen_random_uuid(),3,'Late step');raise exception 'Sealed version appended';exception when insufficient_privilege then null;end;
 begin update tw_identity.workflow_versions set title='Changed' where group_id=g1;raise exception 'Sealed version modified';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner2,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 begin perform tw_identity.workflow_accept_route(org,g1,1,s2,route,g2,1,true);raise exception 'Stale acceptance accepted';exception when serialization_failure then null;end;
 q:=tw_identity.workflow_accept_route(org,g1,1,s2,route,g2,2,true);
 if q->>'accepted' is distinct from 'true' or not tw_identity.workflow_route_is_accepted(org,g1,1,s2,route) then raise exception 'Exact acceptance missing';end if;
 if tw_identity.workflow_accept_route(org,g1,1,s2,route,g2,2,true) is distinct from q or (select revision from tw_identity.groups where id=g2)<>3 then raise exception 'Acceptance replay changed revision';end if;
 -- Publish a later source version without mutating first publication.
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner1,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 p:=tw_identity.workflow_publish(org,g1,2,gen_random_uuid(),jsonb_set(source,'{title}','"New version"'),true);
 if p->>'version' is distinct from '2' or (select title from tw_identity.workflow_versions where group_id=g1 and version=1)<>'Source'
 or tw_identity.workflow_route_is_accepted(org,g1,2,s2,route) then raise exception 'Version or acceptance inherited incorrectly';end if;
end $$;
rollback;
