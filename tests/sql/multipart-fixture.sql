-- Shared synthetic multipart fixtures. Caller owns the transaction.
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

update tw_identity.data_intake_gate set enabled=true,processing_enabled=true,attachment_planning_enabled=true,
 attachment_reservations_enabled=true,attachment_transfers_enabled=true,attachment_cleanup_enabled=true,
 file_lifecycle_enabled=true,managed_cleanup_worker_enabled=true where singleton;
insert into tw_identity.intake_rule_versions(org_id,group_id,version,instructions,metadata_fields,repeat_policy,published_by)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'Fixture','[]','concurrent','00000000-0000-4000-8000-000000000001');
insert into tw_identity.attachment_rule_versions(org_id,group_id,rule_version,mode,destination_id,slots,published_by)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'talaworks_managed','60000000-0000-4000-8000-000000000001','[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Fixture document","minFiles":1,"maxFiles":2,"maxBytes":null,"allowedMimeTypes":["application/pdf"]}]','00000000-0000-4000-8000-000000000001');
-- Publish both immutable policies before any case uses this version.
insert into tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,policy,destination_id,slots)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'required_files','60000000-0000-4000-8000-000000000001','[{"slotId":"70000000-0000-4000-8000-000000000002","label":"Decision document","minFiles":1,"maxFiles":2,"maxBytes":null,"allowedMimeTypes":["application/pdf"]}]');

insert into tw_identity.group_attachment_plans(org_id,group_id,mode,destination_id,slots)
select org_id,group_id,mode,destination_id,slots from tw_identity.attachment_rule_versions;
update tw_identity.groups set status='active' where id='30000000-0000-4000-8000-000000000001';
update tw_identity.data_intake_gate set approval_output_enabled=true,staff_output_pages_enabled=true,staff_output_transfers_enabled=true,staff_output_cleanup_worker_enabled=true where singleton;
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key)
values ('80000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',1,gen_random_uuid());
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id)
values ('80000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),'submitted',now(),gen_random_uuid());
insert into tw_identity.data_case_workflow(submission_id,state) values ('80000000-0000-4000-8000-000000000002','in_review');
insert into tw_identity.approval_output_drafts(id,submission_id,author_id,case_revision)
values ('a0000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',1);
select set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))::text,true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
