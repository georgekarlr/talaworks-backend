-- Disposable synthetic evidence: interrupted staff start and applicant part.
\set ON_ERROR_STOP on
begin;
\ir multipart-fixture.sql
grant tw_attachment_http_transfer,tw_attachment_http_cleanup to authenticator;
insert into tw_attachment_http_private.registry values
('transfer','10000000-0000-4000-8000-000000000011',true),
('cleanup','10000000-0000-4000-8000-000000000013',true);
do $$declare f regprocedure;r text;begin
 foreach f in array array['public.tw_attachment_http_multipart_cleanup_begin(uuid,uuid,text,text)'::regprocedure,'tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text)'::regprocedure,'public.tw_attachment_http_multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'public.tw_attachment_http_multipart_recovery_target(uuid,uuid,text,text)'::regprocedure,'tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text)'::regprocedure,'public.tw_attachment_http_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'public.tw_attachment_http_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure] loop
  foreach r in array array['anon','authenticated','service_role','tw_attachment_http_transfer','tw_attachment_http_cleanup'] loop
   if has_function_privilege(r,f,'EXECUTE') is distinct from (r='tw_attachment_http_cleanup') then raise exception 'Multipart cleanup ACL mismatch % %',r,f;end if;
  end loop;
 end loop;
 foreach f in array array['tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_identity.multipart_recovery_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure] loop
  if has_function_privilege('tw_attachment_http_cleanup',f,'EXECUTE') or has_function_privilege('tw_attachment_http_transfer',f,'EXECUTE') then raise exception 'Raw multipart domain grant';end if;
 end loop;
end $$;

update tw_identity.data_intake_gate set multipart_sessions_enabled=true,multipart_cleanup_enabled=true where singleton;
do $t$
declare a uuid:='80000000-0000-4000-8000-000000000001';s uuid:='80000000-0000-4000-8000-000000000002';d uuid:='a0000000-0000-4000-8000-000000000001';r uuid;sid uuid;v jsonb;
begin
 r:=(tw_identity.reserve_attachment(a,1,'70000000-0000-4000-8000-000000000001',gen_random_uuid(),5000001,'application/pdf',repeat('c',64))).id;
 v:=tw_identity.multipart_begin(a,null,r,1,1);sid:=(v->'progress'->>'sessionId')::uuid;
 perform tw_identity.multipart_record_started(sid,'fixture-applicant-upload');
 perform tw_identity.multipart_claim_part(sid,1,0,5000000,repeat('a',40),repeat('c',64));
 update tw_identity.attachment_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=r;
 perform set_config('tw.fixture_cleanup_a',sid::text,true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
 v:=tw_identity.reserve_output_attachment(d,1,'70000000-0000-4000-8000-000000000002',gen_random_uuid(),5000001,'application/pdf',repeat('c',64));r:=(v->>'reservationId')::uuid;
 v:=tw_identity.multipart_begin(s,d,r,1,1);sid:=(v->'progress'->>'sessionId')::uuid;
 update tw_identity.approval_output_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=r;
 perform set_config('tw.fixture_cleanup_o',sid::text,true);
end $t$;
update tw_identity.data_intake_gate set multipart_sessions_enabled=false,attachment_transfers_enabled=false,enabled=false,processing_enabled=false where singleton;
set session authorization authenticator;
set local role tw_attachment_http_cleanup;
select set_config('request.jwt.claims',jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','tw_attachment_http_cleanup','sub','10000000-0000-4000-8000-000000000013','session_id','10000000-0000-4000-8000-000000000014','is_anonymous',false,'iat',floor(extract(epoch from statement_timestamp()))::bigint,'exp',floor(extract(epoch from statement_timestamp()))::bigint+240)::text,true);
do $t$
declare sid uuid;dst uuid:='60000000-0000-4000-8000-000000000001';fp text:=repeat('a',64);w jsonb;r jsonb;v jsonb;provider text;kind text;
begin
 foreach sid in array array[current_setting('tw.fixture_cleanup_a')::uuid,current_setting('tw.fixture_cleanup_o')::uuid] loop
  begin perform public.tw_attachment_http_multipart_cleanup_begin(sid,dst,repeat('f',64),'talaworks_managed');raise exception 'Wrong binding accepted';exception when insufficient_privilege then null;end;
  w:=public.tw_attachment_http_multipart_cleanup_begin(sid,dst,fp,'talaworks_managed');
  if w->>'action'<>'recovery_required' then raise exception 'Unresolved write authorized removal';end if;
  r:=public.tw_attachment_http_multipart_recovery_target(sid,dst,fp,'talaworks_managed');kind:=r->>'kind';
  if sid=current_setting('tw.fixture_cleanup_a')::uuid then
   if kind<>'part' then raise exception 'Missing pending part';end if;provider:='fixture-applicant-upload';
   begin perform public.tw_attachment_http_multipart_record_recovered(sid,(w->>'transferAttemptId')::uuid,(w->'target'->>'objectId')::uuid,dst,fp,'talaworks_managed',kind,provider,(r->>'partAttemptId')::uuid,1,5000000,repeat('a',40),repeat('f',64));raise exception 'Wrong recovery hash';exception when insufficient_privilege then null;end;
   perform public.tw_attachment_http_multipart_record_recovered(sid,(w->>'transferAttemptId')::uuid,(w->'target'->>'objectId')::uuid,dst,fp,'talaworks_managed',kind,provider,(r->>'partAttemptId')::uuid,1,5000000,repeat('a',40),repeat('c',64));
  else
   if kind<>'start' then raise exception 'Missing pending start';end if;provider:='fixture-staff-upload';
   perform public.tw_attachment_http_multipart_record_recovered(sid,(w->>'transferAttemptId')::uuid,(w->'target'->>'objectId')::uuid,dst,fp,'talaworks_managed',kind,provider,null,null,null,null,null);
  end if;
  w:=public.tw_attachment_http_multipart_cleanup_begin(sid,dst,fp,'talaworks_managed');
  if w->>'action'<>'cancel' then raise exception 'Recovered upload not cancellable';end if;
  if public.tw_attachment_http_multipart_cleanup_begin(sid,dst,fp,'talaworks_managed')->>'action'<>'verify_absence' then raise exception 'Duplicate cancel authorized';end if;
  begin perform public.tw_attachment_http_multipart_release_capacity(sid,(w->>'cleanupKey')::uuid,(w->>'transferAttemptId')::uuid,(w->'target'->>'objectId')::uuid,dst,fp,'talaworks_managed',provider,'cancel');raise exception 'Release before absence';exception when insufficient_privilege then null;end;
  v:=public.tw_attachment_http_multipart_cleanup_absent(sid,(w->>'cleanupKey')::uuid,(w->>'transferAttemptId')::uuid,(w->'target'->>'objectId')::uuid,dst,fp,'talaworks_managed',provider,'cancel');
  if v->>'action'<>'confirmed' then raise exception 'Absence not persisted';end if;
  v:=public.tw_attachment_http_multipart_release_capacity(sid,(w->>'cleanupKey')::uuid,(w->>'transferAttemptId')::uuid,(w->'target'->>'objectId')::uuid,dst,fp,'talaworks_managed',provider,'cancel');
  if v->'released' is distinct from 'true'::jsonb or public.tw_attachment_http_multipart_release_capacity(sid,(w->>'cleanupKey')::uuid,(w->>'transferAttemptId')::uuid,(w->'target'->>'objectId')::uuid,dst,fp,'talaworks_managed',provider,'cancel') is distinct from v then raise exception 'Release/replay mismatch';end if;
 end loop;
end $t$;
reset role;
reset session authorization;
do $$begin
 if tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>0 or (select count(*) from tw_identity.multipart_upload_sessions where capacity_released_at is not null)<>2 then raise exception 'Multipart cleanup accounting mismatch';end if;
end $$;
rollback;
select 'REAL D2 HTTP MULTIPART RECOVERY FIXTURE PASSED' as result;

-- Separate real-domain interrupted-finalization fixture for both domains.
begin;
\ir multipart-fixture.sql
grant tw_attachment_http_transfer,tw_attachment_http_cleanup to authenticator;
insert into tw_attachment_http_private.registry values
('transfer','10000000-0000-4000-8000-000000000011',true),
('cleanup','10000000-0000-4000-8000-000000000013',true);
update tw_identity.data_intake_gate set multipart_sessions_enabled=true,multipart_cleanup_enabled=true where singleton;
do $t$
declare a uuid:='80000000-0000-4000-8000-000000000001';s uuid:='80000000-0000-4000-8000-000000000002';d uuid:='a0000000-0000-4000-8000-000000000001';r uuid;sid uuid;v jsonb;n integer;provider text;part_attempt uuid;part_bytes bigint;hash1 text;
begin
 for n in 1..2 loop
  if n=1 then
   r:=(tw_identity.reserve_attachment(a,1,'70000000-0000-4000-8000-000000000001',gen_random_uuid(),5000001,'application/pdf',repeat('c',64))).id;
   v:=tw_identity.multipart_begin(a,null,r,1,1);provider:='fixture-applicant-finish';
  else
   perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
   v:=tw_identity.reserve_output_attachment(d,1,'70000000-0000-4000-8000-000000000002',gen_random_uuid(),5000001,'application/pdf',repeat('c',64));r:=(v->>'reservationId')::uuid;
   v:=tw_identity.multipart_begin(s,d,r,1,1);provider:='fixture-staff-finish';
  end if;
  sid:=(v->'progress'->>'sessionId')::uuid;
  perform tw_identity.multipart_record_started(sid,provider);
  v:=tw_identity.multipart_claim_part(sid,1,0,5000000,repeat('a',40),repeat('c',64));
  perform tw_identity.multipart_confirm_part(sid,(v->>'partAttemptId')::uuid,provider,1,5000000,repeat('a',40));
  v:=tw_identity.multipart_claim_part(sid,2,5000000,1,repeat('b',40),repeat('c',64));
  perform tw_identity.multipart_confirm_part(sid,(v->>'partAttemptId')::uuid,provider,2,1,repeat('b',40));
  perform tw_identity.multipart_begin_finalize(sid);
  if n=1 then
   update tw_identity.attachment_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=r;
   perform set_config('tw.fixture_finish_a',sid::text,true);
  else
   update tw_identity.approval_output_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=r;
   perform set_config('tw.fixture_finish_o',sid::text,true);
  end if;
 end loop;
end $t$;
update tw_identity.data_intake_gate set multipart_sessions_enabled=false,attachment_transfers_enabled=false,enabled=false,processing_enabled=false where singleton;
set session authorization authenticator;
set local role tw_attachment_http_cleanup;
select set_config('request.jwt.claims',jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','tw_attachment_http_cleanup','sub','10000000-0000-4000-8000-000000000013','session_id','10000000-0000-4000-8000-000000000014','is_anonymous',false,'iat',floor(extract(epoch from statement_timestamp()))::bigint,'exp',floor(extract(epoch from statement_timestamp()))::bigint+240)::text,true);
do $t$
declare sid uuid;dst uuid:='60000000-0000-4000-8000-000000000001';fp text:=repeat('a',64);w jsonb;r jsonb;v jsonb;provider text;k uuid;attempt uuid;obj uuid;
begin
 foreach sid in array array[current_setting('tw.fixture_finish_a')::uuid,current_setting('tw.fixture_finish_o')::uuid] loop
  w:=public.tw_attachment_http_multipart_cleanup_begin(sid,dst,fp,'talaworks_managed');
  if w->>'action' is distinct from 'recovery_required' or w->'cleanupKey' is distinct from 'null'::jsonb then raise exception 'Unresolved finalization admitted';end if;
  r:=public.tw_attachment_http_multipart_recovery_target(sid,dst,fp,'talaworks_managed');
  if r->>'kind' is distinct from 'finish' or r->'work' is distinct from w then raise exception 'Finish recovery target mismatch';end if;
  provider:=w->>'providerId';attempt:=(w->>'transferAttemptId')::uuid;obj:=(w->'target'->>'objectId')::uuid;
  begin perform public.tw_attachment_http_multipart_record_recovered(sid,attempt,obj,dst,fp,'talaworks_managed','finish',provider,null,null,5000000,null,repeat('c',64));raise exception 'Wrong finish bytes accepted';exception when insufficient_privilege then null;end;
  begin perform public.tw_attachment_http_multipart_record_recovered(sid,attempt,obj,dst,fp,'talaworks_managed','finish',provider,null,null,5000001,null,repeat('f',64));raise exception 'Wrong finish hash accepted';exception when insufficient_privilege then null;end;
  begin perform public.tw_attachment_http_multipart_record_recovered(sid,attempt,obj,dst,fp,'talaworks_managed','finish','wrong-generation',null,null,5000001,null,repeat('c',64));raise exception 'Wrong finish generation accepted';exception when insufficient_privilege then null;end;
  v:=public.tw_attachment_http_multipart_record_recovered(sid,attempt,obj,dst,fp,'talaworks_managed','finish',provider,null,null,5000001,null,repeat('c',64));
  if v->>'state' is distinct from 'finalize_pending' or v->>'confirmedBytes' is distinct from '5000001' then raise exception 'Recovered finish projection mismatch';end if;
  if public.tw_attachment_http_multipart_recovery_target(sid,dst,fp,'talaworks_managed')->>'kind' is distinct from 'none' then raise exception 'Recovered finish not durable';end if;
  w:=public.tw_attachment_http_multipart_cleanup_begin(sid,dst,fp,'talaworks_managed');k:=(w->>'cleanupKey')::uuid;
  if w->>'action' is distinct from 'delete' or k is null then raise exception 'Recovered finish did not permit exact deletion';end if;
  begin perform public.tw_attachment_http_multipart_release_capacity(sid,k,attempt,obj,dst,fp,'talaworks_managed',provider,'delete');raise exception 'Release before absence';exception when insufficient_privilege then null;end;
  v:=public.tw_attachment_http_multipart_cleanup_absent(sid,k,attempt,obj,dst,fp,'talaworks_managed',provider,'delete');
  if v->>'action' is distinct from 'confirmed' then raise exception 'Recovered finish absence not recorded';end if;
  v:=public.tw_attachment_http_multipart_release_capacity(sid,k,attempt,obj,dst,fp,'talaworks_managed',provider,'delete');
  if v->'released' is distinct from 'true'::jsonb or public.tw_attachment_http_multipart_release_capacity(sid,k,attempt,obj,dst,fp,'talaworks_managed',provider,'delete') is distinct from v then raise exception 'Recovered finish release/replay mismatch';end if;
 end loop;
end $t$;
reset role;
reset session authorization;
do $$begin
 if tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>0 or (select count(*) from tw_identity.multipart_upload_sessions where capacity_released_at is not null and canonical_committed_at is null and finished_generation is not null)<>2 then raise exception 'Recovered finish accounting mismatch';end if;
end $$;
rollback;
select 'REAL D2 HTTP MULTIPART FINALIZATION RECOVERY FIXTURE PASSED' as result;
