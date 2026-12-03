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
 owner1 uuid:='00000000-0000-4000-8000-000000000001';applicant uuid:='00000000-0000-4000-8000-000000000002';
 manager uuid:='00000000-0000-4000-8000-000000000003';owner2 uuid:='00000000-0000-4000-8000-000000000004';
 journey uuid:=gen_random_uuid();v1 uuid:=gen_random_uuid();v2 uuid:=gen_random_uuid();step1 uuid:=gen_random_uuid();step2 uuid:=gen_random_uuid();
 inst uuid:=gen_random_uuid();form1 uuid:=gen_random_uuid();extra uuid:=gen_random_uuid();unit uuid:=gen_random_uuid();req uuid:=gen_random_uuid();k uuid:=gen_random_uuid();p jsonb;
 t record;role_name text;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_instances_enabled or workflow_owner_deletion_enabled) then raise exception 'Workflow gate enabled';end if;
 for t in select c.oid from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname like 'workflow_%' loop
  foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
   if pg_catalog.has_table_privilege(role_name,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_any_column_privilege(role_name,t.oid,'SELECT,INSERT,UPDATE,REFERENCES') then raise exception 'Workflow relation exposed';end if;
  end loop;
 end loop;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if pg_catalog.has_function_privilege(role_name,'tw_identity.workflow_request_owner_deletion(uuid,uuid,uuid,integer,uuid,boolean)','EXECUTE') then raise exception 'Deletion command exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Workflow fixture',owner1);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner1,true),(org,manager,false),(org,owner2,true);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g1,org,'First group',owner1,'paused'),(g2,org,'Second group',owner2,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g1,owner1,'Owner'),(org,g1,manager,'Manager'),(org,g2,owner2,'Owner');
 insert into tw_identity.workflow_versions(org_id,group_id,version,title,published_by) values(org,g1,1,'Registration',owner1),(org,g2,1,'Assessment',owner2);
 insert into tw_identity.workflow_steps(org_id,group_id,version,id,position,title,allow_additional) values(org,g1,1,step1,1,'Initial',true),(org,g2,1,step2,1,'Assessment',false);
 insert into tw_identity.workflow_forms(org_id,group_id,version,step_id,id,purpose,definition) values(org,g1,1,step1,form1,'primary','{"title":"Initial","instructions":"","fields":[]}'),(org,g1,1,step1,extra,'additional','{"title":"Extra","instructions":"","fields":[]}');
 insert into tw_identity.workflow_routes(org_id,group_id,version,step_id,id,kind,target_group_id,target_version,target_step_id) values(org,g1,1,step1,gen_random_uuid(),'next_group',g2,1,step2);
 insert into tw_identity.workflow_applications(id,org_id,applicant_id,creation_key) values(journey,org,applicant,gen_random_uuid());
 insert into tw_identity.workflow_visits(id,org_id,application_id,group_id,version,visit_number,state) values(v1,org,journey,g1,1,1,'transferred'),(v2,org,journey,g2,1,2,'active');
 insert into tw_identity.workflow_step_instances(id,org_id,group_id,version,visit_id,step_id,sequence,state) values(inst,org,g1,1,v1,step1,1,'completed');
 insert into tw_identity.workflow_submission_units(id,org_id,group_id,version,visit_id,step_id,step_instance_id,form_id,kind,required,request_key) values(unit,org,g1,1,v1,step1,inst,form1,'primary',true,gen_random_uuid());
 insert into tw_identity.workflow_submission_units(id,org_id,group_id,version,visit_id,step_id,step_instance_id,form_id,kind,required,requested_by,request_key) values(req,org,g1,1,v1,step1,inst,extra,'additional',false,manager,gen_random_uuid());
 begin
  insert into tw_identity.workflow_submission_units(org_id,group_id,version,visit_id,step_id,step_instance_id,form_id,kind,required,requested_by,request_key) values(org,g1,1,v1,step1,inst,form1,'additional',false,manager,gen_random_uuid());
  raise exception 'Wrong form purpose accepted';
 exception when foreign_key_violation then null;end;
 insert into tw_identity.workflow_chat_entries(org_id,visit_id,sender_id,kind,body) values(org,v1,applicant,'message','Fixture message');
 insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,submission_unit_id) values(org,v1,'submission_requested',req);
 begin insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,submission_unit_id) values(org,v2,'submission_requested',req);raise exception 'Cross group request exposed';exception when foreign_key_violation then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner1,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 begin perform tw_identity.workflow_request_owner_deletion(org,g1,v1,1,k,true);raise exception 'Default-off deletion accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_owner_deletion_enabled=true where singleton;
 begin perform tw_identity.workflow_request_owner_deletion(org,g1,v1,1,k,false);raise exception 'Unconfirmed deletion accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_request_owner_deletion(org,g1,v1,2,k,true);raise exception 'Stale revision accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.workflow_request_owner_deletion(org,g2,v2,1,k,true);raise exception 'Org owner bypass accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_request_owner_deletion(org,g1,v2,1,k,true);raise exception 'Cross group visit accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform tw_identity.workflow_request_owner_deletion(org,g1,v1,1,k,true);raise exception 'Manager deletion accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner1,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 p:=tw_identity.workflow_request_owner_deletion(org,g1,v1,1,k,true);
 if p->>'state' is distinct from 'deletion_pending' or p->>'revision' is distinct from '2' then raise exception 'Deletion request mismatch';end if;
 if tw_identity.workflow_request_owner_deletion(org,g1,v1,1,k,true) is distinct from p then raise exception 'Deletion replay changed receipt';end if;
 begin update tw_identity.workflow_visits set state='active' where id=v1;raise exception 'Frozen visit updated';exception when insufficient_privilege then null;end;
 begin update tw_identity.workflow_submission_units set answers='{"new":"value"}' where id=unit;raise exception 'Frozen answer changed';exception when insufficient_privilege then null;end;
 begin insert into tw_identity.workflow_chat_entries(org_id,visit_id,sender_id,kind,body) values(org,v1,applicant,'message','Late message');raise exception 'Frozen chat written';exception when insufficient_privilege then null;end;
 if (select revision from tw_identity.workflow_visits where id=v1)<>2 or (select revision from tw_identity.workflow_visits where id=v2)<>1 or (select count(*) from tw_identity.workflow_submission_units where visit_id=v1)<>2 then raise exception 'Owner request erased or affected unrelated data';end if;
 insert into tw_identity.workflow_chat_entries(org_id,visit_id,sender_id,kind,body) values(org,v2,applicant,'message','Other group remains active');
end $$;
rollback;
