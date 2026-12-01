begin;
do $$begin
 if exists(select 1 from pg_catalog.pg_roles r where r.rolname in ('anon','authenticated','tw_attachment_service','tw_attachment_cleanup') and has_function_privilege(r.rolname,'tw_identity.service_output_command(uuid,jsonb)','EXECUTE')) then raise exception 'Output command privilege boundary failed';end if;
end $$;

-- Run only inside the disposable transaction. A file-output rule and a later
-- data-only rule must retain separate, immutable approval affordances.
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

insert into tw_identity.intake_rule_versions(org_id,group_id,version,instructions,metadata_fields,repeat_policy,published_by)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',2,'Fixture','[]','concurrent','00000000-0000-4000-8000-000000000001');
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id)
values ('80000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',2,'90000000-0000-4000-8000-000000000002','submitted',now(),gen_random_uuid());
insert into tw_identity.data_case_workflow(submission_id,state)
values ('80000000-0000-4000-8000-000000000001','in_review'),('80000000-0000-4000-8000-000000000002','in_review');
update tw_identity.data_intake_gate set enabled=true,processing_enabled=true where singleton;
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001';
 file_case uuid:='80000000-0000-4000-8000-000000000001'; plain_case uuid:='80000000-0000-4000-8000-000000000002'; detail jsonb;
begin
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
 detail:=public.tw_d1_staff_detail(org,grp,file_case);
 if (detail->'allowedCommands') is distinct from '["reject"]'::jsonb then raise exception 'File policy legacy approval exposed or rejection missing';end if;
 begin perform public.tw_d1_staff_command(org,grp,file_case,1,'approve','Reviewed');raise exception 'File policy legacy approval accepted';exception when insufficient_privilege then null;end;
 detail:=public.tw_d1_staff_detail(org,grp,plain_case);
 if (detail->'allowedCommands') is distinct from '["approve","reject"]'::jsonb then raise exception 'Status-only approval changed';end if;
 detail:=public.tw_d1_staff_command(org,grp,plain_case,1,'approve','Reviewed');
 if detail->'workflow'->>'state' is distinct from 'approved' then raise exception 'Status-only approval failed';end if;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
 begin perform public.tw_d1_staff_detail(org,grp,file_case);raise exception 'Applicant read staff detail';exception when insufficient_privilege then null;end;
end $$;
reset role;


-- Privileged disposable fixture: inject a synthetic manifest and canonical claims.
-- No service grants, login, TLS, scanner, or provider verification are simulated as real.
update tw_identity.data_intake_gate set approval_output_enabled=true,attachment_reservations_enabled=true,
 attachment_transfers_enabled=true,attachment_cleanup_enabled=true,file_lifecycle_enabled=true,
 managed_cleanup_worker_enabled=true,attachment_downloads_enabled=true,approval_output_downloads_enabled=true where singleton;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001';
 grp uuid:='30000000-0000-4000-8000-000000000001';
 s uuid:='80000000-0000-4000-8000-000000000001';
 dst uuid:='60000000-0000-4000-8000-000000000001';
 slot uuid:='70000000-0000-4000-8000-000000000001';
 request_key uuid:='90000000-0000-4000-8000-000000000003';
 d uuid; r uuid; a uuid; obj uuid; att uuid; v jsonb; original_receipt uuid;
 owner_claim text:='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
 applicant_claim text:='{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}';
 manager_claim text:='{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}';
begin
 perform set_config('request.jwt.claims',owner_claim,true);
 perform set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId',dst,'mode','talaworks_managed','fingerprint',repeat('a',64)))::text,true);
 select receipt_id into strict original_receipt from tw_identity.data_submissions where id=s;
 v:=tw_identity.service_output_command(s,'{"kind":"create","caseRevision":1}');
 d:=(v->>'draftId')::uuid;
 if d is null or (v->>'revision')::int is distinct from 1 then raise exception 'Output draft creation failed';end if;
 begin perform tw_identity.approve_and_release_output(d,1,1,'Reviewed',true);raise exception 'Missing required output approved';exception when serialization_failure then null;end;
 v:=tw_identity.reserve_output_attachment(d,1,slot,request_key,400,'application/pdf',repeat('b',64));
 r:=(v->>'reservationId')::uuid;
 if v->>'submissionId' is distinct from s::text or v->>'draftId' is distinct from d::text or v->>'slotId' is distinct from slot::text then raise exception 'Output reservation scope projection mismatch';end if;
 if r is null or tw_identity.reserve_output_attachment(d,1,slot,request_key,400,'application/pdf',repeat('b',64)) is distinct from v then raise exception 'Reservation replay failed';end if;
 begin perform tw_identity.reserve_output_attachment(d,1,slot,gen_random_uuid(),400,'application/pdf',repeat('b',64));raise exception 'Slot limit exceeded';exception when serialization_failure then null;end;
 v:=tw_identity.claim_output_attachment(d,r,1);
 if v->>'submissionId' is distinct from s::text or v->>'draftId' is distinct from d::text or v->>'slotId' is distinct from slot::text then raise exception 'Output claim scope projection mismatch';end if;
 a:=(v->>'attemptId')::uuid;obj:=(v->>'objectId')::uuid;
 begin perform tw_identity.claim_output_attachment(d,r,1);raise exception 'Duplicate claim accepted';exception when serialization_failure then null;end;
 perform tw_identity.record_output_stored(r,a,obj,'fixture-output-generation');
 begin perform tw_identity.commit_verified_output(d,r,a,1,obj,'fixture-output-generation',399,repeat('b',64),'application/pdf');raise exception 'Wrong size committed';exception when insufficient_privilege then null;end;
 v:=tw_identity.commit_verified_output(d,r,a,1,obj,'fixture-output-generation',400,repeat('b',64),'application/pdf');
 att:=(v->>'attachmentId')::uuid;
 if att is null or (v->>'revision')::int is distinct from 2 or tw_identity.destination_charged_bytes(dst)<>400 then raise exception 'Output commit or accounting failed';end if;
 perform set_config('request.jwt.claims',applicant_claim,true);
 if tw_identity.released_output_list(s)->'items' is distinct from '[]'::jsonb then raise exception 'Unreleased output visible';end if;
 begin perform tw_identity.service_output_read_target(s,att);raise exception 'Unreleased target visible';exception when insufficient_privilege then null;end;
 begin perform tw_identity.staff_output_status(s);raise exception 'Applicant management accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',manager_claim,true);
 begin perform tw_identity.approve_and_release_output(d,1,1,'Reviewed',true);raise exception 'Stale revision accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.approve_and_release_output(d,1,2,' ',true);raise exception 'Blank reason approved';exception when invalid_parameter_value then null;end;
 if exists(select 1 from tw_identity.approval_output_releases where submission_id=s) or (select state from tw_identity.data_case_workflow where submission_id=s)<>'in_review' then raise exception 'Failed approval was not atomic';end if;
 v:=tw_identity.service_output_command(s,jsonb_build_object('kind','approve_release','draftId',d,'caseRevision',1,'revision',2,'reason','Reviewed','confirm',true));
 if v->'released' is distinct from 'true'::jsonb or (v->>'caseRevision')::int is distinct from 2 or v->'allowedCommands' is distinct from '[]'::jsonb then raise exception 'Atomic release projection failed';end if;
 if not exists(select 1 from tw_identity.data_case_workflow where submission_id=s and state='approved' and decision='approved') or not exists(select 1 from tw_identity.approval_output_releases where submission_id=s and draft_id=d and draft_revision=2) or (select receipt_id from tw_identity.data_submissions where id=s) is distinct from original_receipt then raise exception 'Approval or receipt persistence failed';end if;
 perform set_config('request.jwt.claims',applicant_claim,true);
 v:=tw_identity.released_output_list(s);
 if jsonb_array_length(v->'items')<>1 or v->'items'->0->>'attachmentId' is distinct from att::text or (v->'items'->0 ?| array['generation','objectId','destinationId','sha256','filename']) then raise exception 'Unsafe or missing released projection';end if;
 v:=tw_identity.service_output_read_target(s,att);
 if v->>'generation' is distinct from 'fixture-output-generation' or v->>'objectId' is distinct from obj::text then raise exception 'Wrong read target';end if;
 perform set_config('request.jwt.claims',manager_claim,true);
 perform tw_identity.data_staff_command(org,grp,s,2,'close','Completed');
 if jsonb_array_length(tw_identity.released_output_list(s)->'items')<>1 then raise exception 'Closed approval lost output';end if;
 begin perform tw_identity.request_output_cleanup(d,r,2);raise exception 'Released output cleanup accepted';exception when insufficient_privilege then null;end;
 if tw_identity.destination_charged_bytes(dst)<>400 then raise exception 'Released output lost charge';end if;
 -- Registry availability is advisory, while private read targets require exact
 -- current manifest and actor scope. A wrong binding must not route elsewhere.
 perform set_config('request.jwt.claims',applicant_claim,true);
 perform set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId',dst,'mode','talaworks_managed','fingerprint',repeat('f',64)))::text,true);
 begin perform tw_identity.service_output_read_target(s,att);raise exception 'Wrong manifest exposed target';exception when insufficient_privilege then null;end;
 perform set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId',dst,'mode','talaworks_managed','fingerprint',repeat('a',64)))::text,true);
 perform set_config('request.jwt.claims',owner_claim,true);
 perform public.tw_c2_revoke_member(org,'00000000-0000-4000-8000-000000000003');
 perform set_config('request.jwt.claims',manager_claim,true);
 begin perform tw_identity.released_output_list(s);raise exception 'Revoked staff read output list';exception when insufficient_privilege then null;end;
 begin perform tw_identity.service_output_read_target(s,att);raise exception 'Revoked staff read output target';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',applicant_claim,true);
 if jsonb_array_length(tw_identity.released_output_list(s)->'items')<>1 then raise exception 'Staff revocation removed applicant access';end if;
 update tw_identity.data_intake_gate set approval_output_downloads_enabled=false where singleton;
 begin perform tw_identity.released_output_list(s);raise exception 'Disabled output download gate bypassed';exception when insufficient_privilege then null;end;
 begin perform tw_identity.service_output_read_target(s,att);raise exception 'Disabled output read gate bypassed';exception when insufficient_privilege then null;end;

end $$;

rollback;
