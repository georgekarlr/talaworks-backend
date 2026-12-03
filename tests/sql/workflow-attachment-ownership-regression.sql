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
 dst uuid:=gen_random_uuid();other_dst uuid:=gen_random_uuid();step_id_var uuid:=gen_random_uuid();template_id uuid:=gen_random_uuid();
 amount_id uuid:=gen_random_uuid();file_id uuid:=gen_random_uuid();extra_id uuid:=gen_random_uuid();route_id uuid:=gen_random_uuid();
 journey uuid;v tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;
 form jsonb;definition jsonb;conditions jsonb;rule jsonb;role_name text;
 r tw_identity.workflow_attachment_reservations%rowtype;bad tw_identity.workflow_attachment_reservations%rowtype;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_attachment_ownership_enabled) then raise exception 'Ownership enabled by default';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_table_privilege(role_name,'tw_identity.workflow_attachment_reservations','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
   or has_any_column_privilege(role_name,'tw_identity.workflow_attachment_reservations','SELECT,INSERT,UPDATE,REFERENCES')
   or has_function_privilege(role_name,'tw_identity.workflow_attachment_ownership_guard()','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.destination_charged_bytes(uuid)','EXECUTE')
  then raise exception 'Workflow ownership exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Attachment fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Registration','00000000-0000-4000-8000-000000000001','paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,g,applicant,owner_id);
 insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes) values(dst,org,g,'talaworks_managed','Fixture',1000),(other_dst,org,g,'talaworks_managed','Other',1000);
 insert into tw_identity.managed_destination_bindings(destination_id,provider,fingerprint) values(dst,'b2_native_v4',repeat('a',64)),(other_dst,'b2_native_v4',repeat('b',64));
 update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id in (dst,other_dst);
 form:=jsonb_build_object('title','Application','instructions','','fields',jsonb_build_array(
 jsonb_build_object('id',amount_id,'type','number','label','Amount','description','','required',true),
 jsonb_build_object('id',file_id,'type','attachment','label','Proof','description','','required',true,'minFiles',1,'maxFiles',2,'maxBytes',800,'allowedMimeTypes',jsonb_build_array('application/pdf')),
 jsonb_build_object('id',extra_id,'type','attachment','label','Other document','description','','required',false,'minFiles',0,'maxFiles',null,'maxBytes',null,'allowedMimeTypes',jsonb_build_array('application/pdf'))));
 definition:=jsonb_build_object('title','Registration','steps',jsonb_build_array(jsonb_build_object('id',step_id_var,'title','Assessment','allowAdditional',false,'primary',jsonb_build_object('id',template_id,'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',route_id,'kind','approve')))));
 rule:=jsonb_build_object('kind','compare','fieldId',amount_id,'op','gte','value',100);
 conditions:=jsonb_build_object('steps',jsonb_build_array(jsonb_build_object('stepId',step_id_var,'primary',jsonb_build_object('templateId',template_id,'conditions',jsonb_build_object('visibility',jsonb_build_array(jsonb_build_object('fieldId',file_id,'when',rule)),'routes','[]'::jsonb,'fallbackRouteIds',jsonb_build_array(route_id))),'additional','[]'::jsonb)));
 -- Only the disposable database owner seeds a future publication shape.
 -- No public or private operational publication writer selects a destination yet.
 insert into tw_identity.workflow_versions(org_id,group_id,version,title,published_by,publication_key,publication_revision,publication_definition,advanced_conditions,attachment_destination_id)
 values(org,g,1,'Registration',owner_id,gen_random_uuid(),2,definition,conditions,dst);
 insert into tw_identity.workflow_steps(org_id,group_id,version,id,position,title,allow_additional) values(org,g,1,step_id_var,1,'Assessment',false);
 insert into tw_identity.workflow_forms(org_id,group_id,version,step_id,id,purpose,definition) values(org,g,1,step_id_var,template_id,'primary',form);
 insert into tw_identity.workflow_routes(org_id,group_id,version,step_id,id,kind) values(org,g,1,step_id_var,route_id,'approve');
 perform tw_identity.workflow_validate_advanced_publication(org,g,1,conditions);
 update tw_identity.workflow_versions set sealed_at=clock_timestamp() where org_id=org and group_id=g and version=1;
 begin update tw_identity.workflow_versions set attachment_destination_id=other_dst where org_id=org and group_id=g and version=1;raise exception 'Sealed binding changed';exception when insufficient_privilege then null;end;
 update tw_identity.groups set status='active' where id=g;
 update tw_identity.data_intake_gate set workflow_instances_enabled=true,workflow_owner_deletion_enabled=true where singleton;
 begin insert into tw_identity.workflow_admissions values(org,g,1);raise exception 'Bound workflow admission enabled';exception when insufficient_privilege then null;end;
 insert into tw_identity.workflow_applications(org_id,applicant_id,creation_key) values(org,applicant,gen_random_uuid()) returning id into journey;
 begin insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(org,journey,g,1,1);raise exception 'Bound visit created';exception when insufficient_privilege then null;end;
 -- Seed synthetic visit only; restore exact trigger before testing commands.
 alter table tw_identity.workflow_visits disable trigger workflow_visit_version_guard;
 insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(org,journey,g,1,1) returning * into v;
 alter table tw_identity.workflow_visits enable trigger workflow_visit_version_guard;
 u:=tw_identity.workflow_open_step(v,step_id_var,1);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 r.id:=gen_random_uuid();r.org_id:=org;r.group_id:=g;r.version:=1;r.application_id:=journey;r.applicant_id:=applicant;
 r.visit_id:=v.id;r.step_id:=step_id_var;r.step_instance_id:=u.step_instance_id;r.form_id:=template_id;r.submission_id:=u.id;
 r.field_id:=file_id;r.request_key:=gen_random_uuid();r.destination_id:=dst;r.binding_mode:='talaworks_managed';r.binding_fingerprint:=repeat('a',64);r.object_id:=gen_random_uuid();
 r.visit_revision:=1;r.step_revision:=1;r.submission_revision:=1;r.expected_bytes:=300;r.expected_mime:='application/pdf';r.expected_sha256:=repeat('c',64);
 r.created_at:=clock_timestamp();r.expires_at:=r.created_at+interval '5 minutes';
 begin insert into tw_identity.workflow_attachment_reservations select (r).*;raise exception 'Default-off ownership accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_attachment_ownership_enabled=true where singleton;
 begin insert into tw_identity.workflow_attachment_reservations select (r).*;raise exception 'Hidden field reserved';exception when insufficient_privilege then null;end;
 perform tw_identity.workflow_save_submission(org,g,journey,v.id,u.step_instance_id,u.id,1,1,jsonb_build_object(amount_id::text,100),false);
 r.visit_revision:=2;r.submission_revision:=2;
 bad:=r;bad.applicant_id:=owner_id;
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Wrong applicant accepted';exception when insufficient_privilege then null;end;
 bad:=r;bad.form_id:=gen_random_uuid();
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Wrong template accepted';exception when insufficient_privilege then null;end;
 bad:=r;bad.visit_revision:=1;
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Stale revision accepted';exception when serialization_failure then null;end;
 bad:=r;bad.destination_id:=other_dst;bad.binding_fingerprint:=repeat('b',64);
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Wrong destination accepted';exception when insufficient_privilege then null;end;
 bad:=r;bad.binding_fingerprint:=repeat('d',64);
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Wrong fingerprint accepted';exception when insufficient_privilege then null;end;
 bad:=r;bad.expected_bytes:=801;
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Field byte limit ignored';exception when invalid_parameter_value then null;end;
 bad:=r;bad.expected_mime:='image/png';
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'MIME policy ignored';exception when invalid_parameter_value then null;end;
 if tw_identity.destination_charged_bytes(dst)<>0 then raise exception 'Rejected reservation charged';end if;
 insert into tw_identity.workflow_attachment_reservations select (r).*;
 if tw_identity.destination_charged_bytes(dst)<>300 or tw_identity.destination_charged_bytes(other_dst)<>0 then raise exception 'Destination charge mismatch';end if;
 bad:=r;bad.id:=gen_random_uuid();bad.object_id:=gen_random_uuid();
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Duplicate request accepted';exception when unique_violation then null;end;
 bad.request_key:=gen_random_uuid();
 insert into tw_identity.workflow_attachment_reservations select (bad).*;
 bad.id:=gen_random_uuid();bad.object_id:=gen_random_uuid();bad.request_key:=gen_random_uuid();bad.expected_bytes:=1;
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Field count exceeded';exception when serialization_failure then null;end;
 bad.field_id:=extra_id;bad.expected_bytes:=401;
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Destination quota exceeded';exception when serialization_failure then null;end;
 bad.expected_bytes:=400;
 insert into tw_identity.workflow_attachment_reservations select (bad).*;
 if tw_identity.destination_charged_bytes(dst)<>1000 then raise exception 'Live charge mismatch';end if;
 begin update tw_identity.workflow_attachment_reservations set expected_bytes=1 where id=r.id;raise exception 'Reservation charge changed';exception when insufficient_privilege then null;end;
 begin delete from tw_identity.workflow_attachment_reservations where id=r.id;raise exception 'Unverified charge released';exception when insufficient_privilege then null;end;
 -- Hide a previously applicable field: original charge remains.
 perform tw_identity.workflow_save_submission(org,g,journey,v.id,u.step_instance_id,u.id,2,2,jsonb_build_object(amount_id::text,99),false);
 if tw_identity.destination_charged_bytes(dst)<>1000 then raise exception 'Hidden files released capacity';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_request_owner_deletion(org,g,v.id,3,gen_random_uuid(),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 bad.id:=gen_random_uuid();bad.object_id:=gen_random_uuid();bad.request_key:=gen_random_uuid();bad.visit_revision:=4;bad.submission_revision:=3;
 begin insert into tw_identity.workflow_attachment_reservations select (bad).*;raise exception 'Frozen visit reserved';exception when insufficient_privilege then null;end;
 if tw_identity.destination_charged_bytes(dst)<>1000 or (select count(*) from tw_identity.workflow_attachment_reservations where destination_id=dst)<>3 then raise exception 'Unexpected final accounting';end if;
end $$;
rollback;
