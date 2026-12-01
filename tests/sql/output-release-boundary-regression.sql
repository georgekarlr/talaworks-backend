begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where approval_output_enabled) then raise exception 'Unexpected activation';end if;
 if has_function_privilege('authenticated','tw_identity.approve_and_release_output(uuid,integer,integer,text,boolean)','EXECUTE') or has_function_privilege('tw_attachment_service','tw_identity.approve_and_release_output(uuid,integer,integer,text,boolean)','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.bound_output_cleanup_target(uuid,uuid,text,text)','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)','EXECUTE') then raise exception 'Output release privilege boundary failed';end if;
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

-- Synthetic rows only, no real claims or provider writes.
do $$declare d uuid:='a0000000-0000-4000-8000-000000000001';r uuid:='b0000000-0000-4000-8000-000000000001';dst uuid:='60000000-0000-4000-8000-000000000001';slots jsonb;begin
 select v.slots into strict slots from tw_identity.approval_output_rule_versions v;
 if tw_identity.output_ready_for_release(d,slots,dst) then raise exception 'Unverified output accepted';end if;
 update tw_identity.approval_output_reservations set attempt_id=gen_random_uuid(),claim_revision=1,generation='fixture-generation',committed_at=now(),attachment_id=gen_random_uuid() where id=r;
 if not tw_identity.output_ready_for_release(d,slots,dst) then raise exception 'Verified fixture rejected';end if;
 -- A nested rollback validates release freezing without preserving a synthetic release.
 insert into tw_identity.data_case_workflow(submission_id,state) values ('80000000-0000-4000-8000-000000000001','in_review');
 begin
  insert into tw_identity.approval_output_releases(draft_id,submission_id,case_revision,draft_revision,released_by) values(d,'80000000-0000-4000-8000-000000000001',1,1,'00000000-0000-4000-8000-000000000001');
  begin perform tw_identity.mark_output_for_cleanup(d,r);raise exception 'Released output cleanup accepted';exception when insufficient_privilege then null;end;
  begin update tw_identity.approval_output_reservations set generation='other' where id=r;raise exception 'Released output changed';exception when insufficient_privilege then null;end;
  raise exception 'Fixture rollback' using errcode='P7777';
 exception when sqlstate 'P7777' then null;
 end;
 update tw_identity.data_case_workflow set state='rejected',decision='rejected' where submission_id='80000000-0000-4000-8000-000000000001';
 if not exists(select 1 from tw_identity.approval_output_reservations where id=r and cleanup_key is not null and released_at is null) then raise exception 'Rejection did not preserve pending cleanup';end if;
 if tw_identity.output_ready_for_release(d,slots,dst) or tw_identity.destination_charged_bytes(dst)<>1000 then raise exception 'Pending removal lost charge or allowed release';end if;
end $$;
-- Reconciliation candidates stay charged when the physical generation is unknown.
-- Unclaimed cancellation must not require provider deletion. Repeated marking
-- of a claimed reservation must preserve the original reconciliation identity.
do $$declare d uuid:='a0000000-0000-4000-8000-000000000001';dst uuid:='60000000-0000-4000-8000-000000000001';s uuid:='70000000-0000-4000-8000-000000000001';u uuid;c uuid;k uuid;requested timestamptz;begin
 insert into tw_identity.approval_output_reservations(draft_id,destination_id,slot_id,request_key,expected_bytes,expected_mime,expected_sha256,expires_at)
 values(d,dst,s,gen_random_uuid(),100,'application/pdf',repeat('c',64),now()+interval '5 minutes') returning id into u;
 insert into tw_identity.approval_output_reservations(draft_id,destination_id,slot_id,request_key,expected_bytes,expected_mime,expected_sha256,expires_at,attempt_id,claim_revision)
 values(d,dst,s,gen_random_uuid(),200,'application/pdf',repeat('d',64),now()+interval '5 minutes',gen_random_uuid(),1) returning id into c;
 if tw_identity.destination_charged_bytes(dst)<>1300 then raise exception 'Unexpected fixture charge';end if;
 perform tw_identity.mark_output_for_cleanup(d,u);
 if not exists(select 1 from tw_identity.approval_output_reservations where id=u and released_at is not null and cleanup_key is null) then raise exception 'Unclaimed cancellation not released';end if;
 perform tw_identity.mark_output_for_cleanup(d,c);
 select cleanup_key,cleanup_requested_at into strict k,requested from tw_identity.approval_output_reservations where id=c;
 if k is null or requested is null then raise exception 'Unknown-generation cleanup not marked';end if;
 perform tw_identity.mark_output_for_cleanup(d,c);
 if not exists(select 1 from tw_identity.approval_output_reservations where id=c and cleanup_key=k and cleanup_requested_at=requested and released_at is null and generation is null) then raise exception 'Reconciliation identity changed or uncertain charge released';end if;
 if tw_identity.destination_charged_bytes(dst)<>1200 then raise exception 'Unknown generation lost charge';end if;
end $$;
rollback;
