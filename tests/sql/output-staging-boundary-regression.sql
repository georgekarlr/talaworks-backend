begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where approval_output_enabled) then raise exception 'Unexpected output activation';end if;
 if exists(select 1 from pg_catalog.pg_roles r where r.rolname in ('anon','authenticated','tw_attachment_service','tw_attachment_cleanup') and
 (has_table_privilege(r.rolname,'tw_identity.approval_output_drafts','SELECT,INSERT,UPDATE,DELETE') or has_table_privilege(r.rolname,'tw_identity.approval_output_reservations','SELECT,INSERT,UPDATE,DELETE') or has_function_privilege(r.rolname,'tw_identity.reserve_output_attachment(uuid,integer,uuid,uuid,bigint,text,text)','EXECUTE') or has_function_privilege(r.rolname,'tw_identity.commit_verified_output(uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','EXECUTE'))) then raise exception 'Output staging privilege boundary failed';end if;
 if tw_identity.destination_charged_bytes('10000000-0000-4000-8000-000000000001')<>0 then raise exception 'Unexpected charge';end if;
end $$;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'data'||i||'@example.invalid',now() from generate_series(1,3) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,3) i;
insert into tw_identity.principals(id) select id from auth.users where email like 'data%@example.invalid';
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users where email like 'data%@example.invalid';
insert into tw_identity.organizations(id,name,owner_id) values ('20000000-0000-4000-8000-000000000001','Data fixture','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',true);
insert into tw_identity.groups(id,org_id,name,owner_id,status) values ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Data group','00000000-0000-4000-8000-000000000001','paused');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','Owner');
insert into tw_identity.group_intake_settings(org_id,group_id,instructions,metadata_fields,eligibility_mode) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','Fixture instructions','[{"id":"40000000-0000-4000-8000-000000000001","label":"Amount","type":"number","required":true}]','allowlist');
insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003','Manager');

insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes) values
 ('60000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','talaworks_managed','Managed fixture',10485760);
do $$begin
 begin update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000001';raise exception 'Unbound managed enabled';exception when insufficient_privilege then null;end;
end $$;
insert into tw_identity.managed_destination_bindings(destination_id,provider,fingerprint) values ('60000000-0000-4000-8000-000000000001','b2_native_v4',repeat('a',64));
update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000001';

insert into tw_identity.intake_rule_versions(org_id,group_id,version,instructions,metadata_fields,repeat_policy,published_by) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'Fixture','[]','concurrent','00000000-0000-4000-8000-000000000001');
insert into tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,policy,destination_id,slots) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'required_files','60000000-0000-4000-8000-000000000001','[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Decision document","minFiles":1,"maxFiles":1,"maxBytes":1024,"allowedMimeTypes":["application/pdf"]}]');
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id) values ('80000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',1,'90000000-0000-4000-8000-000000000001','submitted',now(),gen_random_uuid());

-- Direct synthetic fixture rows only; no external writes or grants.
insert into tw_identity.attachment_rule_versions(org_id,group_id,rule_version,mode,destination_id,slots,published_by)
select org_id,group_id,rule_version,'talaworks_managed',destination_id,slots,'00000000-0000-4000-8000-000000000001' from tw_identity.approval_output_rule_versions;
insert into tw_identity.attachment_reservations(org_id,group_id,rule_version,destination_id,submission_id,applicant_id,slot_id,request_key,expected_bytes,expected_sha256,expected_mime,expires_at)
select org_id,group_id,rule_version,'60000000-0000-4000-8000-000000000001',id,applicant_id,'70000000-0000-4000-8000-000000000001',gen_random_uuid(),600,repeat('a',64),'application/pdf',now()+interval '5 minutes' from tw_identity.data_submissions;
insert into tw_identity.approval_output_drafts(id,submission_id,author_id,case_revision)
values('a0000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',1);
insert into tw_identity.approval_output_reservations(id,draft_id,destination_id,slot_id,request_key,expected_bytes,expected_mime,expected_sha256,expires_at)
values('b0000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000001',gen_random_uuid(),400,'application/pdf',repeat('b',64),now()+interval '5 minutes');
do $$declare dst uuid:='60000000-0000-4000-8000-000000000001';begin
 if tw_identity.destination_charged_bytes(dst)<>1000 then raise exception 'Cross-lifecycle quota mismatch';end if;
 -- Exercise the column constraint and stored-generation command at the same boundary.
 begin
  update tw_identity.approval_output_reservations set attempt_id=gen_random_uuid(),claim_revision=1,generation=repeat('a',513) where id='b0000000-0000-4000-8000-000000000001';
  raise exception 'Oversize output generation accepted';
 exception when check_violation then null;end;
 begin
  update tw_identity.approval_output_reservations set attempt_id=gen_random_uuid(),claim_revision=1,generation='invalid/generation' where id='b0000000-0000-4000-8000-000000000001';
  raise exception 'Invalid output generation accepted';
 exception when check_violation then null;end;
 declare r tw_identity.approval_output_reservations%rowtype;
 begin
  update tw_identity.approval_output_reservations set attempt_id=gen_random_uuid(),claim_revision=1 where id='b0000000-0000-4000-8000-000000000001' returning * into r;
  begin perform tw_identity.record_output_stored(r.id,r.attempt_id,r.object_id,'');raise exception 'Empty output generation accepted';exception when invalid_parameter_value then null;end;
  begin perform tw_identity.record_output_stored(r.id,r.attempt_id,r.object_id,repeat('a',513));raise exception 'Oversize output generation accepted';exception when invalid_parameter_value then null;end;
  begin perform tw_identity.record_output_stored(r.id,r.attempt_id,r.object_id,'invalid/generation');raise exception 'Invalid output generation accepted';exception when invalid_parameter_value then null;end;
  perform tw_identity.record_output_stored(r.id,r.attempt_id,r.object_id,repeat('a',512));
  if not exists(select 1 from tw_identity.approval_output_reservations where id=r.id and generation=repeat('a',512)) then raise exception 'Maximum output generation not stored';end if;
  raise exception 'Fixture rollback' using errcode='P7777';
 exception when sqlstate 'P7777' then null;end;
 update tw_identity.approval_output_reservations set released_at=now() where id='b0000000-0000-4000-8000-000000000001';
 if tw_identity.destination_charged_bytes(dst)<>600 then raise exception 'Cancelled output still charged';end if;
end $$;
rollback;
