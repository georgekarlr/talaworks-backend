-- Disposable synthetic provider evidence. No actual upload or cleanup.
begin;
do $$declare f record;r text;begin
 if exists(select 1 from tw_identity.data_intake_gate where multipart_sessions_enabled or multipart_cleanup_enabled or multipart_commit_enabled or multipart_committed_cleanup_enabled) then raise exception 'Multipart unexpectedly enabled';end if;
 for f in select p.oid,p.proname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname='require_multipart_ledger') loop
  foreach r in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
   if pg_catalog.has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'Multipart function exposed: %',f.proname;end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if pg_catalog.has_table_privilege(r,'tw_identity.multipart_upload_sessions','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_any_column_privilege(r,'tw_identity.multipart_upload_sessions','SELECT,INSERT,UPDATE,REFERENCES') or
     pg_catalog.has_table_privilege(r,'tw_identity.multipart_upload_parts','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_any_column_privilege(r,'tw_identity.multipart_upload_parts','SELECT,INSERT,UPDATE,REFERENCES') then raise exception 'Multipart relation exposed';end if;
 end loop;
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
do $$
declare
 s1 uuid:='80000000-0000-4000-8000-000000000001';s2 uuid:='80000000-0000-4000-8000-000000000002';d uuid:='a0000000-0000-4000-8000-000000000001';
 dst uuid:='60000000-0000-4000-8000-000000000001';res uuid;sid uuid;attempt uuid;outres uuid;outsid uuid;
 p jsonb;v jsonb;hash1 text:=repeat('a',40);hash2 text:=repeat('b',40);digest text:=repeat('c',64);
 applicant_claim text:='{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}';
 owner_claim text:='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
begin
 res:=(tw_identity.reserve_attachment(s1,1,'70000000-0000-4000-8000-000000000001',gen_random_uuid(),5000001,'application/pdf',digest)).id;
 begin perform tw_identity.multipart_begin(s1,null,res,1,1);raise exception 'Disabled begin accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set multipart_sessions_enabled=true where singleton;
 begin perform tw_identity.multipart_begin(s1,null,res,1,1);raise exception 'Begin without cleanup gate accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set multipart_cleanup_enabled=true where singleton;
 p:=tw_identity.multipart_begin(s1,null,res,1,1);
 sid:=(p->'progress'->>'sessionId')::uuid;
 if p->>'action' is distinct from 'start' or p->'progress'->>'partBytes' is distinct from '5000000' or p->'progress'->>'partCount' is distinct from '2' or p->'progress'->>'state' is distinct from 'start_pending' then raise exception 'Initial geometry/state mismatch';end if;
 if (select count(*) from tw_identity.attachment_transfer_attempts where reservation_id=res)<>1 then raise exception 'Missing canonical claim';end if;
 if tw_identity.destination_charged_bytes(dst)<>5000001 then raise exception 'Duplicate charge';end if;
 p:=tw_identity.multipart_begin(s1,null,res,1,1);
 if p->>'action' is distinct from 'resume' or p->'progress'->>'sessionId' is distinct from sid::text then raise exception 'Start replay permitted duplicate write';end if;
 begin perform tw_identity.claim_attachment_transfer(res,1);raise exception 'Legacy duplicate claim accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.multipart_claim_part(sid,1,0,5000000,hash1,digest);raise exception 'Part before provider start accepted';exception when serialization_failure then null;end;
 perform tw_identity.multipart_record_started(sid,'fixture-applicant-upload');
 perform tw_identity.multipart_record_started(sid,'fixture-applicant-upload');
 begin perform tw_identity.multipart_record_started(sid,'other-provider');raise exception 'Changed provider accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.multipart_claim_part(sid,2,5000000,1,hash2,digest);raise exception 'Skipped first part';exception when serialization_failure then null;end;
 begin perform tw_identity.multipart_claim_part(sid,1,1,5000000,hash1,digest);raise exception 'Wrong part offset accepted';exception when invalid_parameter_value then null;end;
 p:=tw_identity.multipart_claim_part(sid,1,0,5000000,hash1,digest);attempt:=(p->>'partAttemptId')::uuid;
 if p->>'action' is distinct from 'write' or p->'progress'->>'pendingPart' is distinct from '1' or p->'progress'->>'confirmedBytes' is distinct from '0' then raise exception 'Part intent mismatch';end if;
 p:=tw_identity.multipart_claim_part(sid,1,0,5000000,hash1,digest);
 if p->>'action' is distinct from 'reconcile' or p->>'partAttemptId' is distinct from attempt::text then raise exception 'Uncertain part retransmission authorized';end if;
 begin perform tw_identity.multipart_claim_part(sid,1,0,5000000,hash2,digest);raise exception 'Changed replay accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.multipart_begin_finalize(sid);raise exception 'Incomplete finalize accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.multipart_confirm_part(sid,attempt,'other',1,5000000,hash1);raise exception 'Wrong provider evidence accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.multipart_confirm_part(sid,gen_random_uuid(),'fixture-applicant-upload',1,5000000,hash1);raise exception 'Wrong attempt accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.multipart_confirm_part(sid,attempt,'fixture-applicant-upload',1,4999999,hash1);raise exception 'Wrong length accepted';exception when insufficient_privilege then null;end;
 -- Marker records a known fact even after actor loss; never authorizes a write.
 perform set_config('request.jwt.claims','{}',true);
 p:=tw_identity.multipart_confirm_part(sid,attempt,'fixture-applicant-upload',1,5000000,hash1);
 if p->>'confirmedParts' is distinct from '1' or p->>'confirmedBytes' is distinct from '5000000' or p->>'pendingPart' is not null then raise exception 'Confirmed progress mismatch';end if;
 begin perform tw_identity.multipart_status(sid);raise exception 'Unauthenticated status accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',applicant_claim,true);
 p:=tw_identity.multipart_confirm_part(sid,attempt,'fixture-applicant-upload',1,5000000,hash1);
 if p->>'confirmedParts' is distinct from '1' then raise exception 'Repeated confirmation counted twice';end if;
 if tw_identity.multipart_claim_part(sid,1,0,5000000,hash1,digest)->>'action' is distinct from 'confirmed' then raise exception 'Confirmed part replay authorized write';end if;
 p:=tw_identity.multipart_claim_part(sid,2,5000000,1,hash2,digest);
 p:=tw_identity.multipart_confirm_part(sid,(p->>'partAttemptId')::uuid,'fixture-applicant-upload',2,1,hash2);
 if p->>'confirmedBytes' is distinct from '5000001' then raise exception 'Final short part mismatch';end if;
 p:=tw_identity.multipart_begin_finalize(sid);
 if p->>'action' is distinct from 'finish' or p->'partSha1Array' is distinct from jsonb_build_array(hash1,hash2) then raise exception 'Ordered finish evidence mismatch';end if;
 p:=tw_identity.multipart_begin_finalize(sid);
 if p->>'action' is distinct from 'reconcile' or p ? 'partSha1Array' then raise exception 'Finalize replay authorized another finish';end if;
 v:=tw_identity.multipart_scoped_work(s1,null,res,1,1,sid,'finish',null,null,null,null,null);
 if v->>'action' is distinct from 'reconcile_finish' or v->>'providerId' is distinct from 'fixture-applicant-upload' or v->'target'->>'sessionId' is distinct from sid::text then raise exception 'Scoped work projection mismatch';end if;
 begin perform tw_identity.multipart_scoped_work(s2,null,res,1,1,sid,'status',null,null,null,null,null);raise exception 'Wrong submission scope accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.multipart_record_evidence(sid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('b',64),'talaworks_managed','finish','fixture-applicant-upload',null,null,5000001,null,digest);raise exception 'Wrong binding accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{}',true);
 perform tw_identity.multipart_record_evidence(sid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','finish','fixture-applicant-upload',null,null,5000001,null,digest);
 perform tw_identity.multipart_record_evidence(sid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','finish','fixture-applicant-upload',null,null,5000001,null,digest);
 begin perform tw_identity.record_attachment_stored(res,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,'fixture-applicant-upload');raise exception 'Legacy marker accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',applicant_claim,true);
 v:=tw_identity.multipart_scoped_work(s1,null,res,1,1,sid,'finish',null,null,null,null,null);
 if v->>'action' is distinct from 'finished' or v->>'finished' is distinct from 'true' then raise exception 'Finished marker not durable';end if;
 if exists(select 1 from tw_identity.attachment_transfer_attempts where reservation_id=res and state<>'claimed') then raise exception 'Canonical attempt changed';end if;
 if exists(select 1 from tw_identity.committed_attachments where reservation_id=res) then raise exception 'Ledger committed attachment prematurely';end if;
 -- Exercise commit in a rolled-back subtransaction; preserve the original
 -- unfinished cleanup/recovery cases below. All digests are synthetic.
 begin
  declare ledger tw_identity.multipart_upload_sessions%rowtype; receipt jsonb; replay_receipt jsonb;
  begin
   select * into strict ledger from tw_identity.multipart_upload_sessions where id=sid;
   begin
    perform tw_identity.multipart_commit_verified(s1,null,res,1,1,sid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
    raise exception 'Disabled commit accepted';exception when insufficient_privilege then null;
   end;
   update tw_identity.data_intake_gate set multipart_commit_enabled=true where singleton;
   if tw_identity.multipart_lookup_commit(s1,null,res,1,1,sid) is not null then raise exception 'Uncommitted lookup returned receipt';end if;
   if exists(select 1 from tw_identity.committed_attachments where reservation_id=res) then raise exception 'Receipt lookup committed attachment';end if;
   begin
    perform tw_identity.multipart_lookup_commit(s2,null,res,1,1,sid);raise exception 'Wrong lookup scope accepted';exception when insufficient_privilege then null;
   end;
   begin
    perform tw_identity.multipart_commit_verified(s1,null,res,1,1,sid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload',5000001,repeat('d',64),floor(extract(epoch from ledger.expires_at)*1000)::bigint);
    raise exception 'Mismatched readback accepted';exception when insufficient_privilege then null;
   end;
   begin
    perform tw_identity.multipart_commit_verified(s1,null,res,1,1,sid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','other',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
    raise exception 'Wrong immutable generation accepted';exception when insufficient_privilege then null;
   end;
   perform set_config('request.jwt.claims',owner_claim,true);
   begin
    perform tw_identity.multipart_commit_verified(s1,null,res,1,1,sid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
    raise exception 'Other principal committed applicant attachment';exception when insufficient_privilege then null;
   end;
   perform set_config('request.jwt.claims',applicant_claim,true);
   -- Cleanup and commit exclude one another under the same ledger lock.
   begin
    update tw_identity.attachment_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=res;
    perform tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed');
    begin
     perform tw_identity.multipart_commit_verified(s1,null,res,1,1,sid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
     raise exception 'Frozen applicant commit accepted';exception when serialization_failure or insufficient_privilege then null;
    end;
    raise sqlstate 'TW001';
   exception when sqlstate 'TW001' then null;
   end;
   receipt:=tw_identity.multipart_commit_verified(s1,null,res,1,1,sid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
   if receipt->>'revision' is distinct from '2' or receipt->>'attachmentId' is null or receipt ? 'generation' or receipt ? 'sha256' or receipt ? 'objectId' or receipt ? 'draftId' then raise exception 'Invalid applicant commit receipt';end if;
   if not exists(select 1 from tw_identity.committed_attachments c join tw_identity.attachment_transfer_attempts t on t.reservation_id=c.reservation_id join tw_identity.multipart_upload_sessions m on m.applicant_reservation_id=c.reservation_id where c.reservation_id=res and c.id=(receipt->>'attachmentId')::uuid and t.state='committed' and t.generation='fixture-applicant-upload' and m.canonical_attachment_id=c.id and t.committed_at=m.canonical_committed_at)
    or (select revision from tw_identity.data_submissions where id=s1)<>2 or tw_identity.destination_charged_bytes(dst)<>5000001 then raise exception 'Applicant atomic commitment mismatch';end if;
   if tw_identity.multipart_lookup_commit(s1,null,res,1,1,sid) is distinct from receipt then raise exception 'Applicant receipt lookup mismatch';end if;
   if (select revision from tw_identity.data_submissions where id=s1)<>2 then raise exception 'Receipt lookup changed revision';end if;
   perform set_config('request.jwt.claims',owner_claim,true);
   begin perform tw_identity.multipart_lookup_commit(s1,null,res,1,1,sid);raise exception 'Other principal recovered applicant receipt';exception when insufficient_privilege then null;end;
   perform set_config('request.jwt.claims',applicant_claim,true);
   replay_receipt:=tw_identity.multipart_commit_verified(s1,null,res,1,1,sid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
   if replay_receipt is distinct from receipt or (select revision from tw_identity.data_submissions where id=s1)<>2 then raise exception 'Applicant commit replay changed state';end if;
   begin
    perform tw_identity.multipart_commit_verified(s1,null,res,1,1,sid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload',5000001,repeat('d',64),floor(extract(epoch from ledger.expires_at)*1000)::bigint);
    raise exception 'Changed replay accepted';exception when insufficient_privilege then null;
   end;
   begin
    perform tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed');
    raise exception 'Committed upload admitted to uncommitted cleanup';exception when insufficient_privilege then null;
   end;
   -- Use the existing confirmed applicant removal command. New worker gate
   -- remains off independently of intake and commit.
   perform tw_identity.request_attachment_removal(s1,res,2,true);
   begin perform tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed');raise exception 'Disabled committed cleanup accepted';exception when insufficient_privilege then null;end;
   update tw_identity.data_intake_gate set multipart_committed_cleanup_enabled=true where singleton;
   begin perform tw_identity.attachment_cleanup_target(res);raise exception 'Legacy worker received multipart generation';exception when insufficient_privilege then null;end;
   begin perform tw_identity.multipart_lookup_commit(s1,null,res,1,1,sid);raise exception 'Pending removal receipt recovered';exception when insufficient_privilege or serialization_failure then null;end;
   -- Cleanup is independent of actor and new upload/commit enablement.
   perform set_config('request.jwt.claims','{}',true);
   update tw_identity.data_intake_gate set multipart_sessions_enabled=false,multipart_commit_enabled=false where singleton;
   replay_receipt:=tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed');
   if replay_receipt->>'action' is distinct from 'delete' or replay_receipt->>'providerId' is distinct from 'fixture-applicant-upload' or replay_receipt->>'cleanupKey' is distinct from (select cleanup_key::text from tw_identity.attachment_reservations where id=res) then raise exception 'Committed applicant deletion target mismatch';end if;
   if tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed')->>'action' is distinct from 'verify_absence' then raise exception 'Repeated deletion authorized';end if;
   begin perform tw_identity.multipart_release_capacity(sid,(replay_receipt->>'cleanupKey')::uuid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete');raise exception 'Committed capacity released before absence';exception when insufficient_privilege then null;end;
   begin perform tw_identity.multipart_record_cleanup_absent(sid,(replay_receipt->>'cleanupKey')::uuid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','other-generation','delete');raise exception 'Wrong committed generation accepted';exception when insufficient_privilege then null;end;
   perform tw_identity.multipart_record_cleanup_absent(sid,(replay_receipt->>'cleanupKey')::uuid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete');
   if tw_identity.destination_charged_bytes(dst)<>5000001 then raise exception 'Absence marker prematurely released committed capacity';end if;
   receipt:=tw_identity.multipart_release_capacity(sid,(replay_receipt->>'cleanupKey')::uuid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete');
   if receipt->>'revision' is distinct from '4' or tw_identity.destination_charged_bytes(dst)<>0 or not exists(select 1 from tw_identity.attachment_reservations where id=res and multipart_cleanup_session_id=sid and released_at is not null and release_reason='verified_absent') or not exists(select 1 from tw_identity.attachment_transfer_attempts where reservation_id=res and state='committed' and generation='fixture-applicant-upload') then raise exception 'Committed applicant release mismatch';end if;
   if tw_identity.multipart_release_capacity(sid,(replay_receipt->>'cleanupKey')::uuid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete') is distinct from receipt or (select revision from tw_identity.data_submissions where id=s1)<>4 then raise exception 'Committed applicant double release';end if;
   if tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed')->>'action' is distinct from 'confirmed' then raise exception 'Committed terminal lookup failed';end if;
   raise sqlstate 'TW001';
  end;
 exception when sqlstate 'TW001' then null;
 end;

 perform set_config('request.jwt.claims',owner_claim,true);
 begin perform tw_identity.multipart_status(sid);raise exception 'Different actor accessed applicant session';exception when insufficient_privilege then null;end;
 v:=tw_identity.reserve_output_attachment(d,1,'70000000-0000-4000-8000-000000000002',gen_random_uuid(),5000001,'application/pdf',digest);
 outres:=(v->>'reservationId')::uuid;
 begin perform tw_identity.multipart_begin(s1,d,outres,1,1);raise exception 'Wrong case accepted';exception when insufficient_privilege then null;end;
 p:=tw_identity.multipart_begin(s2,d,outres,1,1);outsid:=(p->'progress'->>'sessionId')::uuid;
 if p->>'action' is distinct from 'start' or outsid is null then raise exception 'Staff start missing';end if;
 if tw_identity.destination_charged_bytes(dst)<>10000002 then raise exception 'Cross-lifecycle capacity mismatch';end if;
 v:=tw_identity.multipart_begin_work(s2,d,outres,1,1);
 if v->>'action' is distinct from 'reconcile_start' then raise exception 'Replay authorized second start';end if;
 begin perform tw_identity.record_output_stored(outres,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,'fixture-staff-upload');raise exception 'Legacy output marker accepted';exception when insufficient_privilege then null;end;
 perform tw_identity.multipart_record_started(outsid,'fixture-staff-upload');
 p:=tw_identity.multipart_claim_part(outsid,1,0,5000000,hash1,digest);
 if p->>'action' is distinct from 'write' then raise exception 'Staff part missing';end if;
 -- Verify staff commitment and exact replay in a separate rollback scope.
 begin
  declare ledger tw_identity.multipart_upload_sessions%rowtype; receipt jsonb; work jsonb;
  begin
   select * into strict ledger from tw_identity.multipart_upload_sessions where id=outsid;
   update tw_identity.data_intake_gate set multipart_commit_enabled=true where singleton;
   begin
    perform tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
    raise exception 'Unfinished staff multipart committed';exception when insufficient_privilege then null;
   end;
   perform tw_identity.multipart_confirm_part(outsid,(p->>'partAttemptId')::uuid,'fixture-staff-upload',1,5000000,hash1);
   work:=tw_identity.multipart_claim_part(outsid,2,5000000,1,hash2,digest);
   perform tw_identity.multipart_confirm_part(outsid,(work->>'partAttemptId')::uuid,'fixture-staff-upload',2,1,hash2);
   perform tw_identity.multipart_begin_finalize(outsid);
   perform tw_identity.multipart_record_evidence(outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','finish','fixture-staff-upload',null,null,5000001,null,digest);
   receipt:=tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
   if receipt->>'revision' is distinct from '2' or receipt->>'draftId' is distinct from d::text or receipt->>'attachmentId' is null or receipt ? 'generation' or receipt ? 'sha256' then raise exception 'Invalid staff commit receipt';end if;
   if not exists(select 1 from tw_identity.approval_output_reservations o join tw_identity.multipart_upload_sessions m on m.output_reservation_id=o.id where o.id=outres and o.attachment_id=(receipt->>'attachmentId')::uuid and o.generation='fixture-staff-upload' and o.committed_at=m.canonical_committed_at and o.attachment_id=m.canonical_attachment_id)
    or (select revision from tw_identity.approval_output_drafts where id=d)<>2 or (select revision from tw_identity.data_submissions where id=s2)<>1 or tw_identity.destination_charged_bytes(dst)<>10000002 then raise exception 'Staff atomic commitment mismatch';end if;
   if tw_identity.multipart_lookup_commit(s2,d,outres,1,1,outsid) is distinct from receipt then raise exception 'Staff receipt lookup mismatch';end if;
   if tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint) is distinct from receipt then raise exception 'Staff replay mismatch';end if;
   perform set_config('request.jwt.claims',applicant_claim,true);
   begin
    perform tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
    raise exception 'Applicant replayed staff receipt';exception when insufficient_privilege then null;
   end;
   begin perform tw_identity.request_output_cleanup(d,outres,2);raise exception 'Applicant authorized staff cleanup';exception when insufficient_privilege then null;end;
   perform set_config('request.jwt.claims',owner_claim,true);
   update tw_identity.data_intake_gate set multipart_committed_cleanup_enabled=true where singleton;
   begin perform tw_identity.multipart_begin_cleanup(outsid,dst,repeat('a',64),'talaworks_managed');raise exception 'Unrequested committed staff cleanup accepted';exception when insufficient_privilege then null;end;
   perform tw_identity.request_output_cleanup(d,outres,2);
   begin perform tw_identity.bound_output_cleanup_target(outres,dst,repeat('a',64),'talaworks_managed');raise exception 'Legacy worker received committed staff target';exception when insufficient_privilege then null;end;
   perform set_config('request.jwt.claims','{}',true);
   work:=tw_identity.multipart_begin_cleanup(outsid,dst,repeat('a',64),'talaworks_managed');
   if work->>'action' is distinct from 'delete' or work->>'providerId' is distinct from 'fixture-staff-upload' or work->>'cleanupKey' is distinct from (select cleanup_key::text from tw_identity.approval_output_reservations where id=outres) then raise exception 'Committed staff deletion target mismatch';end if;
   perform tw_identity.multipart_record_cleanup_absent(outsid,(work->>'cleanupKey')::uuid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload','delete');
   if tw_identity.destination_charged_bytes(dst)<>10000002 then raise exception 'Staff absence marker prematurely freed capacity';end if;
   receipt:=tw_identity.multipart_release_capacity(outsid,(work->>'cleanupKey')::uuid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload','delete');
   if receipt->>'revision' is distinct from '4' or tw_identity.destination_charged_bytes(dst)<>5000001 or not exists(select 1 from tw_identity.approval_output_reservations where id=outres and multipart_cleanup_session_id=outsid and released_at is not null and generation='fixture-staff-upload' and committed_at is not null and attachment_id is not null) or (select revision from tw_identity.data_submissions where id=s2)<>1 then raise exception 'Committed staff release mismatch';end if;
   if tw_identity.multipart_release_capacity(outsid,(work->>'cleanupKey')::uuid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload','delete') is distinct from receipt or (select revision from tw_identity.approval_output_drafts where id=d)<>4 then raise exception 'Committed staff double release';end if;
   raise sqlstate 'TW001';
  end;
 exception when sqlstate 'TW001' then null;
 end;

 perform set_config('request.jwt.claims',applicant_claim,true);
 begin perform tw_identity.multipart_status(outsid);raise exception 'Applicant accessed staff session';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',owner_claim,true);
 update tw_identity.approval_output_drafts set revision=2 where id=d;
 begin perform tw_identity.multipart_status(outsid);raise exception 'Stale draft accessed';exception when serialization_failure then null;end;
 if tw_identity.destination_charged_bytes(dst)<>10000002 then raise exception 'Uncertain parts released capacity';end if;
 -- Synthetic cleanup requests; no provider operation, no capacity release.
 begin perform tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed');raise exception 'Unrequested cleanup accepted';exception when insufficient_privilege then null;end;
 update tw_identity.attachment_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=res;
 update tw_identity.approval_output_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=outres;
 perform set_config('request.jwt.claims','{}',true);
 update tw_identity.data_intake_gate set multipart_sessions_enabled=false where singleton;
 begin perform tw_identity.multipart_begin_cleanup(sid,dst,repeat('b',64),'talaworks_managed');raise exception 'Wrong cleanup binding accepted';exception when insufficient_privilege then null;end;
 v:=tw_identity.multipart_begin_cleanup(outsid,dst,repeat('a',64),'talaworks_managed');
 if v->>'action' is distinct from 'recovery_required' or v->>'cleanupKey' is not null then raise exception 'Pending part authorized removal';end if;
 v:=tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed');
 if v->>'action' is distinct from 'delete' or v->>'cleanupKind' is distinct from 'delete' or v->>'cleanupKey' is null then raise exception 'Known finished generation cleanup missing';end if;
 begin perform tw_identity.multipart_record_cleanup_absent(sid,gen_random_uuid(),(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete');raise exception 'Wrong cleanup key accepted';exception when insufficient_privilege then null;end;
 p:=tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed');
 if p->>'action' is distinct from 'verify_absence' or p->>'cleanupKey' is distinct from v->>'cleanupKey' then raise exception 'Cleanup replay authorized another deletion';end if;
 p:=tw_identity.multipart_record_cleanup_absent(sid,(v->>'cleanupKey')::uuid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete');
 if p->>'action' is distinct from 'confirmed' then raise exception 'Absence marker missing';end if;
 if tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed')->>'action' is distinct from 'confirmed' then raise exception 'Absence marker not durable';end if;
 if tw_identity.destination_charged_bytes(dst)<>10000002 then raise exception 'Cleanup evidence released quota prematurely';end if;
 -- Release only exact durable absence, atomically and once.
 begin perform tw_identity.multipart_release_capacity(sid,gen_random_uuid(),(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete');raise exception 'Wrong release key accepted';exception when insufficient_privilege then null;end;
 p:=tw_identity.multipart_release_capacity(sid,(v->>'cleanupKey')::uuid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete');
 if p->>'released' is distinct from 'true' or p->>'revision' is distinct from '2' or tw_identity.destination_charged_bytes(dst)<>5000001 then raise exception 'Applicant capacity release mismatch';end if;
 if tw_identity.multipart_release_capacity(sid,(v->>'cleanupKey')::uuid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-applicant-upload','delete') is distinct from p then raise exception 'Release replay mismatch';end if;
 if tw_identity.multipart_begin_cleanup(sid,dst,repeat('a',64),'talaworks_managed')->>'action' is distinct from 'confirmed' then raise exception 'Terminal lookup failed';end if;
 if (select revision from tw_identity.data_submissions where id=s1)<>2 or not exists(select 1 from tw_identity.attachment_reservations where id=res and multipart_cleanup_session_id=sid and release_reason='verified_absent') then raise exception 'Applicant release not atomic';end if;
 -- Actor and intake disabled: recover only the exact pending staff part.
 p:=tw_identity.multipart_recovery_target(outsid,dst,repeat('a',64),'talaworks_managed');
 if p->>'kind' is distinct from 'part' or p->'intent'->>'partNumber' is distinct from '1' then raise exception 'Pending recovery target mismatch';end if;
 v:=p->'work';
 begin perform tw_identity.multipart_record_recovered(outsid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','part','fixture-staff-upload',(p->>'partAttemptId')::uuid,1,5000000,hash1,repeat('d',64));raise exception 'Wrong recovery hash accepted';exception when insufficient_privilege then null;end;
 perform tw_identity.multipart_record_recovered(outsid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','part','fixture-staff-upload',(p->>'partAttemptId')::uuid,1,5000000,hash1,digest);
 if tw_identity.multipart_recovery_target(outsid,dst,repeat('a',64),'talaworks_managed')->>'kind' is distinct from 'none' then raise exception 'Recovered part not durable';end if;
 v:=tw_identity.multipart_begin_cleanup(outsid,dst,repeat('a',64),'talaworks_managed');
 if v->>'action' is distinct from 'cancel' then raise exception 'Quiescent staff cancellation denied';end if;
 begin perform tw_identity.multipart_release_capacity(outsid,(v->>'cleanupKey')::uuid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload','cancel');raise exception 'Release without absence accepted';exception when insufficient_privilege then null;end;
 perform tw_identity.multipart_record_cleanup_absent(outsid,(v->>'cleanupKey')::uuid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload','cancel');
 p:=tw_identity.multipart_release_capacity(outsid,(v->>'cleanupKey')::uuid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload','cancel');
 if p->>'revision' is distinct from '3' or tw_identity.destination_charged_bytes(dst)<>0 then raise exception 'Staff capacity release mismatch';end if;
 if not exists(select 1 from tw_identity.approval_output_reservations where id=outres and multipart_cleanup_session_id=outsid and released_at is not null and generation is null and committed_at is null and attachment_id is null) then raise exception 'Staff release invented generation';end if;
 if tw_identity.multipart_release_capacity(outsid,(v->>'cleanupKey')::uuid,(v->>'transferAttemptId')::uuid,(v->'target'->>'objectId')::uuid,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload','cancel') is distinct from p or (select revision from tw_identity.approval_output_drafts where id=d)<>3 then raise exception 'Staff release replay changed revision';end if;


end $$;
rollback;
