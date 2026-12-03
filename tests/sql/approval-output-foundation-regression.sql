begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where approval_output_enabled) then raise exception 'Unexpected output activation';end if;
 if has_table_privilege('authenticated','tw_identity.approval_output_rule_versions','SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('tw_attachment_service','tw_identity.approval_output_rule_versions','SELECT,INSERT,UPDATE,DELETE') then raise exception 'Output policy privilege boundary failed';end if;
 perform tw_identity.validate_approval_output_slots('status_only','[]');
 perform tw_identity.validate_approval_output_slots('required_files','[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Unlimited","minFiles":6,"maxFiles":null,"maxBytes":null,"allowedMimeTypes":["application/pdf"]}]');
 begin perform tw_identity.validate_approval_output_slots('required_files','[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Invalid","minFiles":6,"maxFiles":5,"maxBytes":10000000,"allowedMimeTypes":["application/pdf"]}]');raise exception 'Invalid count accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.validate_approval_output_slots('required_files','[]');raise exception 'Missing required slots accepted';exception when invalid_parameter_value then null;end;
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
do $$begin
 begin insert into tw_identity.data_case_workflow(submission_id,state,decision) values ('80000000-0000-4000-8000-000000000001','approved','approved');raise exception 'Legacy approval bypassed file policy';exception when insufficient_privilege then null;end;
 begin update tw_identity.approval_output_rule_versions set policy='status_only',destination_id=null,slots='[]';raise exception 'Output snapshot rewritten';exception when insufficient_privilege then null;end;
 insert into tw_identity.data_case_workflow(submission_id,state,decision) values ('80000000-0000-4000-8000-000000000001','rejected','rejected');
end $$;
rollback;
