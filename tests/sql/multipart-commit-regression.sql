-- Migration-40-only regression, derived from multipart-ledger-regression.sql.
-- Disposable database only. Apply migrations through multipart commit first.
-- Run: psql -X -v ON_ERROR_STOP=1 -v talaworks_disposable=true -f tests/sql/multipart-commit-regression.sql
-- Synthetic provider evidence only; no external calls. No later receipt/cleanup migrations required.
\set ON_ERROR_STOP on
\if :{?talaworks_disposable}
\else
\set talaworks_disposable false
\endif
\if :talaworks_disposable
\else
\echo 'Refusing: explicit disposable database acknowledgement required'
select 1/0;
\endif
begin;
do $$declare f record;r text;begin
 if exists(select 1 from tw_identity.data_intake_gate where multipart_sessions_enabled or multipart_cleanup_enabled or multipart_commit_enabled) then raise exception 'Multipart unexpectedly enabled';end if;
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
\ir multipart-fixture.sql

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
   -- A pending staff cleanup must deny commit before the ledger is frozen.
   begin
    update tw_identity.approval_output_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=outres;
    begin
     perform tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
     raise exception 'Pending staff cleanup commit accepted';
    exception when serialization_failure or insufficient_privilege then null;
    end;
    if exists(select 1 from tw_identity.multipart_upload_sessions where id=outsid and canonical_committed_at is not null)
      or exists(select 1 from tw_identity.approval_output_reservations where id=outres and (committed_at is not null or attachment_id is not null))
      or (select revision from tw_identity.approval_output_drafts where id=d)<>1
      or tw_identity.destination_charged_bytes(dst)<>10000002
    then raise exception 'Denied staff commit changed canonical state';end if;
    raise sqlstate 'TW001';
   exception when sqlstate 'TW001' then null;
   end;
   receipt:=tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
   if receipt->>'revision' is distinct from '2' or receipt->>'draftId' is distinct from d::text or receipt->>'attachmentId' is null or receipt ? 'generation' or receipt ? 'sha256' then raise exception 'Invalid staff commit receipt';end if;
   if not exists(select 1 from tw_identity.approval_output_reservations o join tw_identity.multipart_upload_sessions m on m.output_reservation_id=o.id where o.id=outres and o.attachment_id=(receipt->>'attachmentId')::uuid and o.generation='fixture-staff-upload' and o.committed_at=m.canonical_committed_at and o.attachment_id=m.canonical_attachment_id)
    or (select revision from tw_identity.approval_output_drafts where id=d)<>2 or (select revision from tw_identity.data_submissions where id=s2)<>1 or tw_identity.destination_charged_bytes(dst)<>10000002 then raise exception 'Staff atomic commitment mismatch';end if;
   if tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint) is distinct from receipt then raise exception 'Staff replay mismatch';end if;
   perform set_config('request.jwt.claims',applicant_claim,true);
   begin
    perform tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
    raise exception 'Applicant replayed staff receipt';exception when insufficient_privilege then null;
   end;
   perform set_config('request.jwt.claims',owner_claim,true);
   if (select revision from tw_identity.approval_output_drafts where id=d)<>2 then raise exception 'Staff replay changed revision';end if;
   if (select count(*) from tw_identity.multipart_upload_sessions where id=outsid and canonical_attachment_id=(receipt->>'attachmentId')::uuid)<>1 then raise exception 'Staff receipt lost canonical link';end if;
   -- A stale revision after another draft update cannot recover the old receipt.
   begin
    update tw_identity.approval_output_drafts set revision=3 where id=d;
    begin
     perform tw_identity.multipart_commit_verified(s2,d,outres,1,1,outsid,ledger.transfer_attempt_id,ledger.object_id,dst,repeat('a',64),'talaworks_managed','fixture-staff-upload',5000001,digest,floor(extract(epoch from ledger.expires_at)*1000)::bigint);
     raise exception 'Stale staff receipt accepted';
    exception when serialization_failure or insufficient_privilege then null;
    end;
    raise sqlstate 'TW001';
   exception when sqlstate 'TW001' then null;
   end;
   raise sqlstate 'TW001';
  end;
 exception when sqlstate 'TW001' then null;
 end;
 if exists(select 1 from tw_identity.multipart_upload_sessions where id in (sid,outsid) and canonical_committed_at is not null)
   or exists(select 1 from tw_identity.committed_attachments where reservation_id=res)
   or (select revision from tw_identity.data_submissions where id=s1)<>1
   or (select revision from tw_identity.approval_output_drafts where id=d)<>1
 then raise exception 'Commit subtransaction rollback left state behind';end if;
end $$;
rollback;
