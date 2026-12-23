-- Isolated candidate regression. All staff, files and storage bindings are synthetic.
begin;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'workflow'||i||'@example.invalid',now() from generate_series(1,4) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,4) i;
insert into tw_identity.principals(id) select id from auth.users where email like 'workflow%@example.invalid';
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users where email like 'workflow%@example.invalid';

create schema admission_test;
create function admission_test.as_actor(n int) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object(
  'sub','00000000-0000-4000-8000-'||lpad(n::text,12,'0'),
  'session_id','10000000-0000-4000-8000-'||lpad(n::text,12,'0'))::text,true);
$$;

create table admission_test.file_case(org uuid,g uuid,dest uuid,app uuid,visit uuid,step uuid,unit_id uuid,
 number_field uuid,file_field uuid,forward uuid,answers jsonb,receipt jsonb,storage_id uuid);

do $$
declare org uuid:='20000000-0000-4000-8000-000000000001';g uuid:=gen_random_uuid();dest uuid:=gen_random_uuid();dst uuid:=gen_random_uuid();
 owner_id uuid:='00000000-0000-4000-8000-000000000001';applicant uuid:='00000000-0000-4000-8000-000000000002';
 manager uuid:='00000000-0000-4000-8000-000000000003';receiver uuid:='00000000-0000-4000-8000-000000000004';
 a uuid:=gen_random_uuid();b uuid:=gen_random_uuid();fa uuid:=gen_random_uuid();fb uuid:=gen_random_uuid();
 amount uuid:=gen_random_uuid();proof uuid:=gen_random_uuid();forward uuid:=gen_random_uuid();reject_id uuid:=gen_random_uuid();approve_id uuid:=gen_random_uuid();
 pub uuid:=gen_random_uuid();app uuid;visit uuid;inst uuid;unit_id uuid;form jsonb;d jsonb;cfg jsonb;rule jsonb;p jsonb;answers jsonb;role_name text;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_verified_files_enabled or workflow_conditional_transfers_enabled or workflow_upload_recovery_enabled or workflow_file_downloads_enabled)
 then raise exception 'New gates enabled by default';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_table_privilege(role_name,'tw_identity.workflow_verified_files','SELECT,INSERT,UPDATE,DELETE')
   or has_function_privilege(role_name,'tw_identity.workflow_commit_verified_file(uuid,uuid,uuid,text,bigint,text,text,uuid,text)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_publish(uuid,uuid,integer,uuid,jsonb,boolean,jsonb,jsonb,uuid)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_file_page(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,text,boolean,uuid,integer)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_claim_upload(uuid)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_download_target(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,text,boolean,uuid)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_file_absence(jsonb,boolean)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_release_file(jsonb,boolean)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_retire_draft_file(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,integer,uuid,text,boolean)','EXECUTE')
   or has_table_privilege(role_name,'tw_identity.workflow_file_releases','SELECT,INSERT,UPDATE,DELETE')
   or has_table_privilege(role_name,'tw_identity.workflow_file_absences','SELECT,INSERT,UPDATE,DELETE')
   or has_table_privilege(role_name,'tw_identity.workflow_file_retirements','SELECT,INSERT,UPDATE,DELETE')
  then raise exception 'Private workflow rights exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Guidance fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true),(org,manager,false);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Guided registration',owner_id,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner'),(org,g,manager,'Manager');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,g,applicant,owner_id);

 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,receiver,true);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(dest,org,'Verification',receiver,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,dest,receiver,'Owner');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,dest,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,dest,applicant,receiver);
 insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes) values(dst,org,g,'talaworks_managed','Storage',1000);
 insert into tw_identity.managed_destination_bindings(destination_id,provider,fingerprint) values(dst,'b2_native_v4',repeat('a',64));
 update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id=dst;
 update tw_identity.data_intake_gate set workflow_decisions_enabled=true,workflow_publication_enabled=true,workflow_advanced_publication_enabled=true,
  workflow_instances_enabled=true,workflow_guidance_enabled=true,workflow_history_enabled=true,workflow_chat_enabled=true,
  workflow_transitions_enabled=true,workflow_advanced_routes_enabled=true,workflow_conditional_admission_enabled=true,
  workflow_attachment_ownership_enabled=true,workflow_attachment_reservations_enabled=true where singleton;
 form:=jsonb_build_object('title','Review','instructions','','fields',jsonb_build_array(
  jsonb_build_object('id',amount,'type','number','label','Count','description','','required',true)));
 perform admission_test.as_actor(4);
 d:=jsonb_build_object('title','Verification','steps',jsonb_build_array(jsonb_build_object('id',b,'title','Check','allowAdditional',false,
  'additional','[]'::jsonb,'primary',jsonb_build_object('id',fb,'definition',form),'routes',jsonb_build_array(jsonb_build_object('id',approve_id,'kind','approve')))));
 cfg:=jsonb_build_object('steps',jsonb_build_array(jsonb_build_object('stepId',b,'additional','[]'::jsonb,
  'primary',jsonb_build_object('templateId',fb,'conditions',jsonb_build_object('visibility','[]'::jsonb,'routes','[]'::jsonb,'fallbackRouteIds',jsonb_build_array(approve_id))))));
 perform tw_identity.workflow_publish(org,dest,1,gen_random_uuid(),d,true,null,cfg);
 perform admission_test.as_actor(1);
 form:=jsonb_insert(form,'{fields,1}',jsonb_build_object('id',proof,'type','attachment','label','Proof','description','','required',true,
  'minFiles',1,'maxFiles',1,'maxBytes',800,'allowedMimeTypes',jsonb_build_array('text/plain')));
 d:=jsonb_build_object('title','Application','steps',jsonb_build_array(jsonb_build_object('id',a,'title','Registration','allowAdditional',false,
  'additional','[]'::jsonb,'primary',jsonb_build_object('id',fa,'definition',form),'routes',jsonb_build_array(
   jsonb_build_object('id',forward,'kind','next_group','targetGroupId',dest,'targetVersion',1,'targetStepId',b),
   jsonb_build_object('id',reject_id,'kind','reject')))));
 rule:=jsonb_build_object('kind','compare','fieldId',amount,'op','gte','value',1);
 cfg:=jsonb_build_object('steps',jsonb_build_array(jsonb_build_object('stepId',a,'additional','[]'::jsonb,'primary',jsonb_build_object('templateId',fa,
  'conditions',jsonb_build_object('visibility',jsonb_build_array(jsonb_build_object('fieldId',proof,'when',rule)),
   'routes',jsonb_build_array(jsonb_build_object('routeId',forward,'when',rule)),'fallbackRouteIds',jsonb_build_array(reject_id))))));
 begin perform tw_identity.workflow_publish(org,g,1,pub,d,true,null,cfg,dst);raise exception 'Disabled file publication';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_verified_files_enabled=true,workflow_conditional_transfers_enabled=true where singleton;
 perform tw_identity.workflow_publish(org,g,1,pub,d,true,null,cfg,dst);
 begin perform tw_identity.workflow_publish(org,g,1,pub,d,true,null,cfg);raise exception 'Destination changed on replay';exception when serialization_failure then null;end;
 if not (tw_identity.workflow_initial_admission(org,g,1,2,false)->'blockers' ? 'cross-group-owner-acceptance-missing') then raise exception 'Acceptance not required';end if;
 perform admission_test.as_actor(4);
 perform tw_identity.workflow_accept_route(org,g,1,a,forward,dest,2,true);
 perform admission_test.as_actor(1);
 if not (tw_identity.workflow_initial_admission(org,g,1,2,false)->'blockers' ? 'cross-group-admission-missing') then raise exception 'Missing destination selected';end if;
 perform admission_test.as_actor(4);
 perform tw_identity.workflow_initial_admission(org,dest,1,3,true);
 update tw_identity.groups set status='active' where id=dest;
 perform admission_test.as_actor(1);
 perform tw_identity.workflow_initial_admission(org,g,1,2,true);
 update tw_identity.groups set status='active' where id=g;
 perform admission_test.as_actor(2);
 p:=tw_identity.workflow_start(org,g,1,gen_random_uuid());
 app:=(p->>'applicationId')::uuid;visit:=(p->>'visitId')::uuid;inst:=(p->>'stepInstanceId')::uuid;unit_id:=(p->>'submissionId')::uuid;
 answers:=jsonb_build_object(amount::text,1);
 begin perform tw_identity.workflow_reserve_attachment(org,g,app,visit,inst,unit_id,1,1,1,proof,gen_random_uuid(),6,'text/plain',repeat('c',64));
  raise exception 'Hidden field accepted';exception when insufficient_privilege then null;end;
 perform tw_identity.workflow_save_submission(org,g,app,visit,inst,unit_id,1,1,answers,false);
 begin perform tw_identity.workflow_save_submission(org,g,app,visit,inst,unit_id,2,2,answers,true);
  raise exception 'Required file skipped';exception when invalid_parameter_value then null;end;
 p:=tw_identity.workflow_reserve_attachment(org,g,app,visit,inst,unit_id,2,1,2,proof,gen_random_uuid(),6,'text/plain',encode(sha256(convert_to('sample','UTF8')),'hex'));
 begin perform tw_identity.workflow_save_submission(org,g,app,visit,inst,unit_id,3,3,answers,true);raise exception 'Reservation counted as upload';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_save_submission(org,g,app,visit,inst,unit_id,3,3,answers,false);raise exception 'Pending upload invalidated';exception when insufficient_privilege then null;end;
 insert into admission_test.file_case values(org,g,dest,app,visit,inst,unit_id,amount,proof,forward,answers,p,dst);
end $$;

-- A timeout is not proof of absence. Isolate each scenario from the
-- successful transfer and admission case below.
do $$
declare c admission_test.file_case%rowtype;
begin
 select * into strict c from admission_test.file_case;
 begin perform tw_identity.workflow_recovery_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,null,10);
  raise exception 'Recovery enabled by default';exception when insufficient_privilege then null;end;
end $$;
update tw_identity.data_intake_gate set workflow_upload_recovery_enabled=true where singleton;

savepoint unused_upload;
do $$
declare c admission_test.file_case%rowtype;rid uuid;p jsonb;q jsonb;
begin
 select * into strict c from admission_test.file_case;
 rid:=(c.receipt->>'reservationId')::uuid;
 perform admission_test.as_actor(4);
 begin perform tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,rid,'cancelled',true);
  raise exception 'Different actor cancelled';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(2);
 p:=tw_identity.workflow_recovery_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,null,10);
 if p#>>'{items,0,state}' is distinct from 'reserved' or p#>>'{items,0,canCancel}' is distinct from 'true'
 then raise exception 'Unused reservation unavailable';end if;
 begin perform tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,2,1,2,rid,'cancelled',true);
  raise exception 'Stale cancellation';exception when serialization_failure then null;end;
 begin perform tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,rid,'cancelled',false);
  raise exception 'No consent';exception when invalid_parameter_value then null;end;
 p:=tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,rid,'cancelled',true);
 if tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,rid,'cancelled',true) is distinct from p
  or tw_identity.destination_charged_bytes(c.storage_id)<>0 or exists(select 1 from tw_identity.workflow_active_reservations)
 then raise exception 'Cancellation replay or charge';end if;
 if not exists(select 1 from tw_identity.workflow_disposal_evidence where reservation_id=rid and proven and kind='cancelled')
 then raise exception 'Missing evidence for never-claimed reservation';end if;
 begin perform tw_identity.workflow_claim_upload(rid);raise exception 'Retired upload claimed';exception when insufficient_privilege then null;end;
 perform tw_identity.workflow_reserve_attachment(c.org,c.g,c.app,c.visit,c.step,c.unit_id,4,1,4,c.file_field,gen_random_uuid(),6,'text/plain',repeat('a',64));
 p:=tw_identity.workflow_recovery_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,5,1,5,null,1);
 q:=tw_identity.workflow_recovery_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,5,1,5,(p->>'nextAfter')::uuid,1);
 if p->>'nextAfter' is null or q->>'nextAfter' is not null or p#>>'{items,0,state}' is not distinct from q#>>'{items,0,state}'
  or tw_identity.destination_charged_bytes(c.storage_id)<>6 then raise exception 'Replacement or pagination';end if;
end $$;
rollback to unused_upload;
release unused_upload;

savepoint interrupted_upload;
do $$
declare c admission_test.file_case%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;attempt uuid;p jsonb;
begin
 select * into strict c from admission_test.file_case;
 select * into strict r from tw_identity.workflow_attachment_reservations;
 attempt:=tw_identity.workflow_claim_upload(r.id);
 begin perform tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,r.id,'cancelled',true);
  raise exception 'Claim cancelled';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,r.id,'abandoned',true);
  raise exception 'Unknown generation abandoned';exception when insufficient_privilege then null;end;
 perform tw_identity.workflow_mark_stored(r.id,attempt,r.object_id,'stored-only');
 perform tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,1,3,r.id,'abandoned',true);
 p:=tw_identity.workflow_cleanup_target(r.id);
 if p->>'generation' is distinct from 'stored-only' or tw_identity.destination_charged_bytes(c.storage_id)<>6
 then raise exception 'Abandoned storage released';end if;
 begin perform tw_identity.workflow_commit_verified_file(r.id,r.object_id,attempt,'stored-only',6,'text/plain',r.expected_sha256,r.destination_id,r.binding_fingerprint);
  raise exception 'Late commit after abandonment';exception when insufficient_privilege then null;end;
end $$;
rollback to interrupted_upload;
release interrupted_upload;

update tw_identity.data_intake_gate set workflow_file_downloads_enabled=true where singleton;
-- BEGIN synthetic readback
do $$
declare r tw_identity.workflow_attachment_reservations%rowtype;attempt uuid;p jsonb;
begin
 perform admission_test.as_actor(2);
 select * into strict r from tw_identity.workflow_attachment_reservations;
 attempt:=tw_identity.workflow_claim_upload(r.id);
 begin perform tw_identity.workflow_claim_upload(r.id);raise exception 'Duplicate claim';exception when unique_violation then null;end;
 perform tw_identity.workflow_mark_stored(r.id,attempt,r.object_id,'generation-1');
 begin perform tw_identity.workflow_commit_verified_file(r.id,r.object_id,attempt,'generation-1',6,'text/plain',repeat('b',64),r.destination_id,r.binding_fingerprint);
  raise exception 'Digest mismatch accepted';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(4);
 begin perform tw_identity.workflow_commit_verified_file(r.id,r.object_id,attempt,'generation-1',6,'text/plain',r.expected_sha256,r.destination_id,r.binding_fingerprint);
  raise exception 'Different actor committed';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(2);
 p:=tw_identity.workflow_commit_verified_file(r.id,r.object_id,attempt,'generation-1',6,'text/plain',r.expected_sha256,r.destination_id,r.binding_fingerprint);
 if tw_identity.workflow_commit_verified_file(r.id,r.object_id,attempt,'generation-1',6,'text/plain',r.expected_sha256,r.destination_id,r.binding_fingerprint) is distinct from p
 then raise exception 'Commit replay changed';end if;
end $$;
-- END synthetic readback

do $$
declare c admission_test.file_case%rowtype;a uuid;t jsonb;
begin
 select * into strict c from admission_test.file_case;
 select attachment_id into strict a from tw_identity.workflow_verified_files;
 perform admission_test.as_actor(2);
 update tw_identity.data_intake_gate set workflow_file_downloads_enabled=false where singleton;
 begin perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,4,'applicant',false,a);
  raise exception 'Disabled download';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_file_downloads_enabled=true where singleton;
 t:=tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,4,'applicant',false,a);
 if t->>'actorId' is distinct from tw_identity.actor()::text or t->>'attachmentId' is distinct from a::text
  or t->>'generation' is distinct from (select generation from tw_identity.workflow_verified_files)
 then raise exception 'Wrong download target';end if;
 begin perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,'applicant',false,a);
  raise exception 'Stale download';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,4,'applicant',false,gen_random_uuid());
  raise exception 'Wrong attachment';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.number_field,4,'applicant',false,a);
  raise exception 'Wrong field';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(3);
 begin perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,4,'staff',false,a);
  raise exception 'Staff read draft';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,4,'applicant',false,a);
  raise exception 'Different applicant';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(2);
end $$;

savepoint detached_upload;
do $$
declare c admission_test.file_case%rowtype;e tw_identity.workflow_verified_files%rowtype;p jsonb;t jsonb;q jsonb;
begin
 select * into strict c from admission_test.file_case;
 select * into strict e from tw_identity.workflow_verified_files;
 p:=tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,4,1,4,e.attachment_id,'detached',true);
 if p->>'state' is distinct from 'detached-held' or tw_identity.destination_charged_bytes(c.storage_id)<>6
  or tw_identity.workflow_file_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,5,'applicant',false,null,10)->'items' is distinct from '[]'::jsonb
 then raise exception 'Detached draft state';end if;
 begin perform tw_identity.workflow_save_submission(c.org,c.g,c.app,c.visit,c.step,c.unit_id,5,5,c.answers,true);
  raise exception 'Detached proof submitted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,5,'applicant',false,e.attachment_id);
  raise exception 'Detached file downloaded';exception when insufficient_privilege then null;end;
 t:=tw_identity.workflow_cleanup_target(e.reservation_id);
 begin perform tw_identity.workflow_release_file(t,false);raise exception 'No marker';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_file_absence(t||'{"generation":"other"}'::jsonb,false);
  raise exception 'Wrong generation';exception when insufficient_privilege then null;end;
 perform tw_identity.workflow_file_absence(t,false);
 if tw_identity.destination_charged_bytes(c.storage_id)<>6 then raise exception 'Marker released capacity';end if;
 if exists(select 1 from tw_identity.workflow_disposal_evidence where reservation_id=e.reservation_id and proven)
 then raise exception 'Unsettled marker counted as proof';end if;
 -- The slot is reusable before cleanup, but both objects are charged. An
 -- absence marker from the earlier draft cannot release after a revision.
 begin
  p:=tw_identity.workflow_reserve_attachment(c.org,c.g,c.app,c.visit,c.step,c.unit_id,5,1,5,c.file_field,gen_random_uuid(),6,'text/plain',repeat('d',64));
  if tw_identity.destination_charged_bytes(c.storage_id)<>12 then raise exception 'Missing held charge';end if;
  perform tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,6,1,6,(p->>'reservationId')::uuid,'cancelled',true);
  begin perform tw_identity.workflow_release_file(t,false);raise exception 'Stale marker applied';exception when insufficient_privilege then null;end;
  if tw_identity.destination_charged_bytes(c.storage_id)<>6 then raise exception 'Stale marker released capacity';end if;
  raise exception 'Reset replacement' using errcode='Z1001';
 exception when sqlstate 'Z1001' then null;end;
 perform admission_test.as_actor(4);
 begin perform tw_identity.workflow_release_file(t,false);raise exception 'Different actor released';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(2);
 q:=tw_identity.workflow_release_file(t,false);
 if tw_identity.workflow_release_file(t,false) is distinct from q or tw_identity.workflow_release_file(t,true) is distinct from q
  or tw_identity.destination_charged_bytes(c.storage_id)<>0 or (select count(*) from tw_identity.audit where event='workflow_file_released')<>1
  or (select revision from tw_identity.workflow_visits where id=c.visit)<>6
 then raise exception 'Release replay changed';end if;
 if not exists(select 1 from tw_identity.workflow_disposal_evidence where reservation_id=e.reservation_id and proven and kind='detached')
 then raise exception 'Detached release omitted from inventory';end if;
end $$;
rollback to detached_upload;
release detached_upload;


do $$
declare c admission_test.file_case%rowtype;v uuid;inst uuid;unit_id uuid;p jsonb;q jsonb;k uuid:=gen_random_uuid();
begin
 select * into strict c from admission_test.file_case;
 if (select count(*) from tw_identity.workflow_verified_files)<>1 or (select count(*) from tw_identity.audit where event='workflow_file_verified')<>1
  or (select tw_identity.destination_charged_bytes(destination_id) from tw_identity.workflow_attachment_reservations)<>6
 then raise exception 'File evidence or storage charge mismatch';end if;
 perform admission_test.as_actor(2);
 begin perform tw_identity.workflow_file_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,3,'applicant',false,null,10);raise exception 'Stale file page';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(3);
 begin perform tw_identity.workflow_file_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,4,'staff',false,null,10);raise exception 'Draft files exposed';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(2);
 begin perform tw_identity.workflow_save_submission(c.org,c.g,c.app,c.visit,c.step,c.unit_id,4,4,jsonb_build_object(c.number_field::text,0),true);
  raise exception 'Hidden committed proof submitted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_save_submission(c.org,c.g,c.app,c.visit,c.step,c.unit_id,4,4,jsonb_build_object(c.number_field::text,0),false);
  raise exception 'Hidden committed proof saved';exception when insufficient_privilege then null;end;
 perform tw_identity.workflow_save_submission(c.org,c.g,c.app,c.visit,c.step,c.unit_id,4,4,c.answers,true);
 begin perform tw_identity.workflow_retire_draft_file(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,5,1,5,(select attachment_id from tw_identity.workflow_verified_files),'detached',true);
  raise exception 'Submitted evidence detached';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(3);
 p:=tw_identity.workflow_file_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,5,'staff',false,null,1);
 if jsonb_array_length(p->'items') is distinct from 1 or p->'nextAfter' is distinct from 'null'::jsonb
  or not tw_identity.workflow_exact_keys(p#>'{items,0}',array['attachmentId','bytes','fieldId','mime','state']) then raise exception 'Unexpected file projection';end if;
 perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,5,'staff',false,(select attachment_id from tw_identity.workflow_verified_files));
 perform tw_identity.workflow_accept_submission(c.org,c.g,c.app,c.visit,c.step,c.unit_id,5,5);
 p:=tw_identity.workflow_available_routes(c.org,c.g,c.app,c.visit,c.step);
 if jsonb_array_length(p->'routes')<>1 or p#>>'{routes,0,targetGroupName}' is distinct from 'Verification' or p#>>'{routes,0,routeId}' is distinct from c.forward::text then raise exception 'Wrong transfer preview %',p;end if;
 update tw_identity.data_intake_gate set workflow_conditional_transfers_enabled=false where singleton;
 begin perform tw_identity.workflow_transition(c.org,c.g,c.app,c.visit,c.step,c.forward,6,3,k,false);raise exception 'Disabled transfer';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_conditional_transfers_enabled=true where singleton;
 update tw_identity.groups set status='paused' where id=c.dest;
 begin perform tw_identity.workflow_transition(c.org,c.g,c.app,c.visit,c.step,c.forward,6,3,k,false);raise exception 'Paused transfer';exception when insufficient_privilege then null;end;
 update tw_identity.groups set status='active' where id=c.dest;
 delete from tw_identity.group_applicants where group_id=c.dest;
 begin perform tw_identity.workflow_transition(c.org,c.g,c.app,c.visit,c.step,c.forward,6,3,k,false);raise exception 'Ineligible transfer';exception when insufficient_privilege then null;end;
 if (select count(*) from tw_identity.workflow_visits)<>1 or exists(select 1 from tw_identity.workflow_transition_receipts) then raise exception 'Partial transfer';end if;
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by)
  select c.org,c.dest,j.applicant_id,g.owner_id from tw_identity.workflow_applications j,tw_identity.groups g where j.id=c.app and g.id=c.dest;
 p:=tw_identity.workflow_transition(c.org,c.g,c.app,c.visit,c.step,c.forward,6,3,k,false);
 if p->>'outcome' is distinct from 'next_group' or tw_identity.workflow_transition(c.org,c.g,c.app,c.visit,c.step,c.forward,6,3,k,false) is distinct from p
  or (select count(*) from tw_identity.workflow_visits)<>2 then raise exception 'Transfer replay failed';end if;
 perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,6,'staff',true,(select attachment_id from tw_identity.workflow_verified_files));
 perform admission_test.as_actor(2);
 perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,6,'applicant',true,(select attachment_id from tw_identity.workflow_verified_files));
 select id into strict v from tw_identity.workflow_visits where application_id=c.app and group_id=c.dest and version=1;
 select id into strict inst from tw_identity.workflow_step_instances where visit_id=v;
 select id into strict unit_id from tw_identity.workflow_submission_units where visit_id=v;
 perform admission_test.as_actor(4);
 begin perform tw_identity.workflow_download_target(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,6,'staff',true,(select attachment_id from tw_identity.workflow_verified_files));
  raise exception 'Receiver downloaded source file';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_file_page(c.org,c.g,c.app,c.visit,c.step,c.unit_id,c.file_field,6,'staff',true,null,10);raise exception 'Source files exposed';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_history_unit_detail(c.org,c.g,c.app,c.visit,c.step,c.unit_id,'staff');raise exception 'Source answers exposed';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_chat_page(c.org,c.g,c.app,c.visit,'staff',null,10);raise exception 'Prior conversation exposed';exception when insufficient_privilege then null;end;
 if exists(select 1 from tw_identity.workflow_decision_notices) then raise exception 'Transfer issued final notice';end if;
 if exists(select 1 from tw_identity.workflow_attachment_reservations where visit_id=v) then raise exception 'Source proof copied';end if;
 perform admission_test.as_actor(2);
 perform tw_identity.workflow_save_submission(c.org,c.dest,c.app,v,inst,unit_id,1,1,c.answers,true);
 perform admission_test.as_actor(4);
 perform tw_identity.workflow_accept_submission(c.org,c.dest,c.app,v,inst,unit_id,2,2);
 q:=tw_identity.workflow_available_routes(c.org,c.dest,c.app,v,inst);
 p:=tw_identity.workflow_transition(c.org,c.dest,c.app,v,inst,(q#>>'{routes,0,routeId}')::uuid,3,3,gen_random_uuid(),false);
 if p->>'visitState' is distinct from 'approved' then raise exception 'Receiving decision failed';end if;
 perform admission_test.as_actor(2);
 p:=tw_identity.workflow_my_decisions(c.org,null,5);
 if jsonb_array_length(p->'items')<>1 or p#>>'{items,0,visitId}' is distinct from v::text
  or p#>>'{items,0,groupId}' is distinct from c.dest::text or p#>>'{items,0,read}' is distinct from 'false'
 then raise exception 'Decision not scoped to receiving visit';end if;
 update tw_identity.data_intake_gate set workflow_retention_enabled=true,workflow_owner_deletion_enabled=true where singleton;
 perform admission_test.as_actor(1);
 begin perform tw_identity.workflow_retention_page(c.org,c.dest,'closed',null,5);
  raise exception 'Organization owner viewed another group';exception when insufficient_privilege then null;end;
 p:=tw_identity.workflow_retention_page(c.org,c.g,'closed',null,5)#>'{items,0}';
 if p->>'visitId' is distinct from c.visit::text or p->>'chargedBytes' is distinct from '6' then raise exception 'Missing retained file';end if;
 perform tw_identity.workflow_retention_command(c.org,c.g,c.visit,(p->>'visitRevision')::int,0,'archive','Transfer closed',null,gen_random_uuid(),true);
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(c.visit,1,(p->>'visitRevision')::int,now()+interval '1 hour',now(),false,0,0,false) returning id into k;
 perform tw_identity.workflow_retention_command(c.org,c.g,c.visit,(p->>'visitRevision')::int,1,'request_deletion','Review complete',k,gen_random_uuid(),true);
 if tw_identity.destination_charged_bytes(c.storage_id)<>6 then raise exception 'Pending request reclaimed space';end if;
 perform admission_test.as_actor(2);
 if tw_identity.workflow_my_decisions(c.org,null,5)#>>'{items,0,visitId}' is distinct from v::text
 then raise exception 'Source request hid receiving decision';end if;
end $$;

-- BEGIN frozen cleanup
create function admission_test.review_frozen(held boolean default false) returns uuid language sql as $$
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 select v.id,e.revision,v.revision,clock_timestamp()+interval '10 minutes',now(),held,0,0,false
 from tw_identity.workflow_visits v join admission_test.file_case c on c.visit=v.id
 join tw_identity.workflow_retention_events e on e.visit_id=v.id order by e.revision desc limit 1 returning id
$$;
-- BEGIN synthetic settlement
do $$
declare c admission_test.file_case%rowtype;d uuid;rid uuid;k uuid;vr int;target jsonb;receipt jsonb;role_name text;
begin
 select * into strict c from admission_test.file_case;
 select id into strict d from tw_identity.workflow_owner_deletions where visit_id=c.visit;
 select revision into strict vr from tw_identity.workflow_visits where id=c.visit;
 rid:=(c.receipt->>'reservationId')::uuid;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_table_privilege(role_name,'tw_identity.workflow_frozen_inventories','SELECT,INSERT,UPDATE,DELETE')
   or has_table_privilege(role_name,'tw_identity.workflow_disposal_evidence','SELECT')
   or has_function_privilege(role_name,'tw_identity.workflow_retention_history(uuid,uuid,uuid,integer,integer,integer)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_frozen_receipt(uuid,uuid,uuid)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_verify_frozen_inventory(uuid,uuid)','EXECUTE')
   or has_table_privilege(role_name,'tw_identity.workflow_frozen_absences','SELECT,INSERT,UPDATE,DELETE')
   or has_function_privilege(role_name,'tw_identity.workflow_frozen_target(uuid,uuid,uuid)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_settle_frozen_absence(jsonb,boolean)','EXECUTE')
  then raise exception 'Frozen cleanup permissions';end if;
 end loop;
 perform admission_test.as_actor(1);
 begin perform tw_identity.workflow_frozen_target(d,null,rid);raise exception 'Gate open';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_frozen_cleanup_enabled=true where singleton;
 select id into strict k from tw_identity.workflow_retention_checks where visit_id=c.visit;
 begin perform tw_identity.workflow_frozen_target(d,k,rid);raise exception 'Pre-freeze review reused';exception when insufficient_privilege then null;end;
 k:=admission_test.review_frozen();
 perform admission_test.as_actor(3);
 begin perform tw_identity.workflow_retention_history(c.org,c.g,c.visit,2,null,5);raise exception 'Manager read history';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_frozen_receipt(d,k,rid);raise exception 'Manager recovered receipt';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_verify_frozen_inventory(d,k);raise exception 'Manager verified inventory';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_frozen_target(d,k,rid);raise exception 'Manager cleanup';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(1);
 begin perform tw_identity.workflow_retention_history(c.org,c.g,(select id from tw_identity.workflow_visits where group_id=c.dest),0,null,5);
  raise exception 'Cross-group history';exception when insufficient_privilege then null;end;
 if tw_identity.workflow_frozen_receipt(d,k,rid) is not null then raise exception 'Receipt before release';end if;
 begin perform tw_identity.workflow_verify_frozen_inventory(d,k);
  raise exception 'Verified before release';exception when insufficient_privilege then null;end;
 -- Simulate an incomplete ledger. Roll back the synthetic rows after the assertion.
 begin
  insert into tw_identity.workflow_file_retirements(reservation_id,kind,visit_revision,step_revision,submission_revision)
   values(rid,'owner_deletion',vr,1,1);
  insert into tw_identity.workflow_file_releases(reservation_id,reason,visit_revision,step_revision,submission_revision)
   values(rid,'verified_absent',vr,1,1);
  if tw_identity.destination_charged_bytes(c.storage_id)<>0 then raise exception 'Missing release fixture';end if;
  perform tw_identity.workflow_verify_frozen_inventory(d,k);
  raise exception 'Verified without absence proof';
 exception when insufficient_privilege then if sqlerrm<>'File verification incomplete' then raise;end if;end;
 target:=tw_identity.workflow_frozen_target(d,k,rid);
 if tw_identity.workflow_settle_frozen_absence(target,true) is not null then raise exception 'Unexpected receipt';end if;
 begin perform tw_identity.workflow_settle_frozen_absence(target||'{"generation":"wrong"}'::jsonb,false);
  raise exception 'Wrong generation';exception when insufficient_privilege then null;end;
 k:=admission_test.review_frozen(true);
 begin perform tw_identity.workflow_settle_frozen_absence(target,false);
  raise exception 'Old target accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_frozen_target(d,k,rid);raise exception 'External hold ignored';exception when insufficient_privilege then null;end;
end $$;

create table admission_test.frozen_job(target jsonb not null);
create function admission_test.frozen_race(cmd text) returns void language plpgsql as $$
declare c admission_test.file_case%rowtype;d uuid;rid uuid;vr int;target jsonb;receipt jsonb;
begin
 select * into strict c from admission_test.file_case;
 select id into strict d from tw_identity.workflow_owner_deletions where visit_id=c.visit;
 select revision into strict vr from tw_identity.workflow_visits where id=c.visit;
 rid:=(c.receipt->>'reservationId')::uuid;
 perform admission_test.as_actor(1);
 if cmd='pin' then
  delete from admission_test.frozen_job;
  insert into admission_test.frozen_job values(tw_identity.workflow_frozen_target(d,admission_test.review_frozen(),rid));
  return;
 end if;
 select j.target into strict target from admission_test.frozen_job j;
 if cmd='hold' then
  perform tw_identity.workflow_retention_command(c.org,c.g,c.visit,vr,2,'hold','Late appeal',null,gen_random_uuid(),true);
  return;
 elsif cmd='resume' then
  perform tw_identity.workflow_retention_command(c.org,c.g,c.visit,vr,3,'release_hold','Reviewed',null,gen_random_uuid(),true);
 elsif cmd='settle' then
  receipt:=tw_identity.workflow_settle_frozen_absence(target,false);
  if receipt->>'state' is distinct from 'released' then raise exception 'Bad receipt';end if;
  return;
 elsif cmd not in ('blocked','assert') then raise exception 'Invalid fixture command';
 end if;
 if cmd in ('blocked','resume') then
  begin perform tw_identity.workflow_settle_frozen_absence(target,false);
   raise exception 'Superseded clearance accepted';
  exception when insufficient_privilege then
   if sqlerrm<>'Fresh clearance required' then raise;end if;
  end;
  if tw_identity.destination_charged_bytes(c.storage_id)<>6 then raise exception 'Premature credit';end if;
  return;
 end if;
 receipt:=tw_identity.workflow_settle_frozen_absence(target,true);
 if receipt->>'state' is distinct from 'released' or receipt is distinct from tw_identity.workflow_settle_frozen_absence(target,true)
  or receipt is distinct from tw_identity.workflow_settle_frozen_absence(target,false)
  or tw_identity.destination_charged_bytes(c.storage_id)<>0
  or (select count(*) from tw_identity.audit where event='workflow_frozen_charge_released')<>1
  or (select count(*) from tw_identity.workflow_frozen_absences)<>1
  or (select revision from tw_identity.workflow_visits where id=c.visit)<>vr
  or tw_identity.workflow_retention_page(c.org,c.g,'deletion_pending',null,5)#>>'{items,0,chargedBytes}' is distinct from '0'
 then raise exception 'Incorrect frozen accounting';end if;
 if tw_identity.workflow_frozen_receipt(d,(target->>'checkId')::uuid,rid) is distinct from receipt
 then raise exception 'Recovery after restart';end if;
 begin perform tw_identity.workflow_frozen_receipt(d,gen_random_uuid(),rid);raise exception 'Wrong receipt';
 exception when insufficient_privilege then null;end;
 perform tw_identity.workflow_retention_command(c.org,c.g,c.visit,vr,4,'hold','Final review',null,gen_random_uuid(),true);
 begin perform tw_identity.workflow_verify_frozen_inventory(d,(target->>'checkId')::uuid);
  raise exception 'Hold allowed final verification';exception when insufficient_privilege then null;end;
 if tw_identity.workflow_frozen_receipt(d,(target->>'checkId')::uuid,rid) is distinct from receipt
 then raise exception 'Hold lost historical receipt';end if;
 perform tw_identity.workflow_retention_command(c.org,c.g,c.visit,vr,5,'release_hold','Resolved',null,gen_random_uuid(),true);
 declare review uuid:=admission_test.review_frozen();proof jsonb;history jsonb;
 begin
  proof:=tw_identity.workflow_verify_frozen_inventory(d,review);
  history:=tw_identity.workflow_retention_history(c.org,c.g,c.visit,6,null,2);
  if proof->>'files' is distinct from '1' or proof is distinct from tw_identity.workflow_verify_frozen_inventory(d,review)
   or history->'fileReview' is distinct from proof or history->>'pending' is distinct from 'true'
   or history->>'nextBefore' is distinct from '5' or history#>>'{items,0,reason}' is distinct from 'Resolved'
   or history#>>'{items,1,action}' is distinct from 'hold' or history#>>'{items,0,byYou}' is distinct from 'true'
   or not tw_identity.workflow_exact_keys(history#>'{items,0}',array['action','at','byYou','reason','revision'])
   or (select count(*) from tw_identity.audit where event='workflow_frozen_inventory_verified')<>1
   or tw_identity.workflow_retention_history(c.org,c.g,c.visit,6,5,2)#>>'{items,0,revision}' is distinct from '4'
  then raise exception 'Final verification or history mismatch';end if;
  begin perform tw_identity.workflow_retention_history(c.org,c.g,c.visit,4,null,2);
   raise exception 'History drift';exception when serialization_failure then null;end;
 end;
 perform admission_test.as_actor(2);
 if jsonb_array_length(tw_identity.workflow_my_decisions(c.org,null,5)->'items')<>1 then raise exception 'Other visit affected';end if;
end $$;

select admission_test.frozen_race('pin');
-- BEGIN ordered cleanup
select admission_test.frozen_race('hold');
select admission_test.frozen_race('blocked');
select admission_test.frozen_race('resume');
select admission_test.frozen_race('pin');
select admission_test.frozen_race('settle');
select admission_test.frozen_race('settle');
select admission_test.frozen_race('assert');

-- An interruption at the last write must roll back every earlier deletion.
create function admission_test.fail_receipt() returns trigger language plpgsql as $$
begin raise exception 'Synthetic interruption' using errcode='Z2001';end $$;
create trigger interrupt_receipt before insert on tw_identity.workflow_erasure_receipts
 for each row execute function admission_test.fail_receipt();
do $$
declare c admission_test.file_case%rowtype;d uuid;k uuid;
begin
 select * into strict c from admission_test.file_case;
 select id into strict d from tw_identity.workflow_owner_deletions;
 perform admission_test.as_actor(1);
 update tw_identity.data_intake_gate set workflow_test_erasure_enabled=true where singleton;
 k:=admission_test.review_frozen(true);
 begin perform tw_identity.workflow_test_erase(c.org,c.g,d,k,true);raise exception 'External hold ignored';exception when insufficient_privilege then null;end;
 k:=admission_test.review_frozen();
 begin perform tw_identity.workflow_test_erase(c.org,c.g,d,k,true);raise exception 'Interruption missing';exception when sqlstate 'Z2001' then null;end;
 if not exists(select 1 from tw_identity.workflow_submission_units where visit_id=c.visit and answers<>'{}'::jsonb)
  or not exists(select 1 from tw_identity.workflow_frozen_inventories where deletion_id=d)
  or not exists(select 1 from tw_identity.workflow_verified_files)
  or exists(select 1 from tw_identity.workflow_erasure_scope) or exists(select 1 from tw_identity.workflow_retired_objects)
  or exists(select 1 from tw_identity.workflow_erasure_receipts)
 then raise exception 'Partial erasure';end if;
end $$;
drop trigger interrupt_receipt on tw_identity.workflow_erasure_receipts;
do $$
declare c admission_test.file_case%rowtype;d uuid;k uuid;receipt jsonb;notice jsonb;object_key uuid;
begin
 select * into strict c from admission_test.file_case;
 select id into strict d from tw_identity.workflow_owner_deletions;
 select object_id into strict object_key from tw_identity.workflow_attachment_reservations where visit_id=c.visit;
 select to_jsonb(n) into strict notice from tw_identity.workflow_decision_notices n;
 select id into k from tw_identity.workflow_retention_checks where visit_id=c.visit order by check_order desc limit 1;
 perform admission_test.as_actor(1);
 receipt:=tw_identity.workflow_test_erase(c.org,c.g,d,k,true);
 if receipt->>'files' is distinct from '1' or tw_identity.workflow_test_erase(c.org,c.g,d,k,true) is distinct from receipt
  or exists(select 1 from tw_identity.workflow_visits where id=c.visit)
  or exists(select 1 from tw_identity.workflow_attachment_reservations where visit_id=c.visit)
  or exists(select 1 from tw_identity.workflow_chat_entries where visit_id=c.visit)
  or exists(select 1 from tw_identity.workflow_submission_units where visit_id=c.visit)
  or not exists(select 1 from tw_identity.workflow_retired_objects where object_id=object_key)
  or tw_identity.destination_charged_bytes(c.storage_id)<>0
  or (select to_jsonb(n) from tw_identity.workflow_decision_notices n) is distinct from notice
  or not exists(select 1 from tw_identity.workflow_applications where id=c.app)
 then raise exception 'Transfer erasure scope';end if;
 begin insert into tw_identity.workflow_attachment_reservations(object_id) values(object_key);
  raise exception 'Retired object reused';exception when serialization_failure then null;end;
 perform admission_test.as_actor(2);
 if tw_identity.workflow_my_decisions(c.org,null,5)#>>'{items,0,visitId}' is distinct from notice->>'visit_id'
 then raise exception 'Receiving approval missing';end if;
 begin perform tw_identity.workflow_start(c.org,c.g,1,(select creation_key from tw_identity.workflow_applications where id=c.app));
  raise exception 'Transferred source recreated';exception when insufficient_privilege then null;end;
end $$;
rollback;
