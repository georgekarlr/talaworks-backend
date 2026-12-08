-- Actual D2 staff multipart functions, synthetic provider facts, rollback.
\set ON_ERROR_STOP on
begin;
\ir multipart-fixture.sql
grant tw_attachment_http_transfer,tw_attachment_http_cleanup to authenticator;
insert into tw_attachment_http_private.registry values
('transfer','10000000-0000-4000-8000-000000000011',true),
('cleanup','10000000-0000-4000-8000-000000000013',true);
do $$begin
 if has_function_privilege('authenticated','public.tw_attachment_http_staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)','EXECUTE') or has_function_privilege('tw_attachment_http_cleanup','public.tw_attachment_http_staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)','EXECUTE') or has_function_privilege('tw_attachment_http_transfer','tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','EXECUTE') or has_any_column_privilege('tw_attachment_http_transfer','tw_identity.multipart_upload_sessions','SELECT,INSERT,UPDATE') then raise exception 'Multipart ACL failed';end if;
end $$;
select set_config('tw.runtime_destinations','',true);
set session authorization authenticator;
set local role tw_attachment_http_transfer;
select set_config('request.jwt.claims',jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','tw_attachment_http_transfer','sub','10000000-0000-4000-8000-000000000011','session_id','10000000-0000-4000-8000-000000000012','is_anonymous',false,'iat',floor(extract(epoch from statement_timestamp()))::bigint,'exp',floor(extract(epoch from statement_timestamp()))::bigint+240)::text,true);
do $t$
declare a uuid:='00000000-0000-4000-8000-000000000001';sa uuid:='10000000-0000-4000-8000-000000000001';sub uuid:='80000000-0000-4000-8000-000000000002';dst uuid:='60000000-0000-4000-8000-000000000001';slot uuid:='70000000-0000-4000-8000-000000000002';
 m jsonb:='[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';v jsonb;res uuid;
begin
 v:=public.tw_attachment_http_output_reserve(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001',1,slot,gen_random_uuid(),5000001,'application/pdf',repeat('c',64));
 res:=(v->>'reservationId')::uuid;
 perform set_config('tw.fixture_res',res::text,true);
 begin perform public.tw_attachment_http_staff_multipart_begin(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1);raise exception 'Disabled multipart admitted';exception when insufficient_privilege then null;end;
end $t$;
reset role;
reset session authorization;
update tw_identity.data_intake_gate set multipart_sessions_enabled=true,multipart_cleanup_enabled=true,multipart_commit_enabled=true where singleton;
set session authorization authenticator;
set local role tw_attachment_http_transfer;
do $t$
declare a uuid:='00000000-0000-4000-8000-000000000001';sa uuid:='10000000-0000-4000-8000-000000000001';sub uuid:='80000000-0000-4000-8000-000000000002';dst uuid:='60000000-0000-4000-8000-000000000001';res uuid:=current_setting('tw.fixture_res')::uuid;
 m jsonb:='[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';
 w jsonb;p jsonb;sid uuid;attempt uuid;obj uuid;pa uuid;expiry bigint;provider text:='fixture-upload';digest text:=repeat('c',64);fingerprint text:=repeat('a',64);original text:=current_setting('request.jwt.claims');
begin
 begin perform public.tw_attachment_http_staff_multipart_begin(a,sa,m,sub,null,res,1,1);raise exception 'Applicant scope admitted';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_multipart_begin(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1);raise exception 'Applicant route accepted staff scope';exception when insufficient_privilege then null;end;
 w:=public.tw_attachment_http_staff_multipart_begin(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1);
 sid:=(w->'target'->>'sessionId')::uuid;attempt:=(w->>'transferAttemptId')::uuid;obj:=(w->'target'->>'objectId')::uuid;expiry:=(w->'target'->>'expiresAt')::bigint;
 if w->>'action' is distinct from 'start' or w->'progress'->>'partCount' is distinct from '2' then raise exception 'Start mismatch';end if;
 w:=public.tw_attachment_http_staff_multipart_begin(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1);
 if w->>'action' is distinct from 'reconcile_start' or w->'target'->>'sessionId' is distinct from sid::text then raise exception 'Start replay mismatch';end if;
 begin perform public.tw_attachment_http_staff_multipart_record(m,sid,attempt,gen_random_uuid(),dst,fingerprint,'talaworks_managed','start',provider,null,null,null,null,null);raise exception 'Foreign object accepted';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_multipart_record(m,sid,attempt,obj,dst,fingerprint,'talaworks_managed','start',provider,null,null,null,null,null);raise exception 'Applicant evidence route accepted staff ledger';exception when insufficient_privilege then null;end;
 p:=public.tw_attachment_http_staff_multipart_record(m,sid,attempt,obj,dst,fingerprint,'talaworks_managed','start',provider,null,null,null,null,null);
 if p->>'state' is distinct from 'uploading' then raise exception 'Start marker failed';end if;
 w:=public.tw_attachment_http_staff_multipart_work(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,'part',1,0,5000000,repeat('a',40),digest);
 pa:=(w->>'partAttemptId')::uuid;
 if w->>'action' is distinct from 'write' then raise exception 'Part claim mismatch';end if;
 w:=public.tw_attachment_http_staff_multipart_work(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,'part',1,0,5000000,repeat('a',40),digest);
 if w->>'action' is distinct from 'reconcile' or w->>'partAttemptId' is distinct from pa::text then raise exception 'Part replay authorized duplicate write';end if;
 begin perform public.tw_attachment_http_staff_multipart_work(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,'finish',null,null,null,null,null);raise exception 'Incomplete finish';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_staff_multipart_work(a,gen_random_uuid(),m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,'status',null,null,null,null,null);raise exception 'Foreign session accepted';exception when insufficient_privilege then null;end;
 p:=public.tw_attachment_http_staff_multipart_record(m,sid,attempt,obj,dst,fingerprint,'talaworks_managed','part',provider,pa,1,5000000,repeat('a',40),digest);
 if p->>'confirmedParts' is distinct from '1' then raise exception 'Part confirmation failed';end if;
 w:=public.tw_attachment_http_staff_multipart_work(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,'part',2,5000000,1,repeat('b',40),digest);
 p:=public.tw_attachment_http_staff_multipart_record(m,sid,attempt,obj,dst,fingerprint,'talaworks_managed','part',provider,(w->>'partAttemptId')::uuid,2,1,repeat('b',40),digest);
 if p->>'confirmedBytes' is distinct from '5000001' then raise exception 'Last part mismatch';end if;
 w:=public.tw_attachment_http_staff_multipart_work(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,'finish',null,null,null,null,null);
 if w->>'action' is distinct from 'finish' or jsonb_array_length(w->'intents')<>2 then raise exception 'Finish mismatch';end if;
 w:=public.tw_attachment_http_staff_multipart_work(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,'finish',null,null,null,null,null);
 if w->>'action' is distinct from 'reconcile_finish' then raise exception 'Finish replay mismatch';end if;
 p:=public.tw_attachment_http_staff_multipart_record(m,sid,attempt,obj,dst,fingerprint,'talaworks_managed','finish',provider,null,null,5000001,null,digest);
 if p->>'state' is distinct from 'finalize_pending' then raise exception 'Finish evidence mismatch';end if;
 if public.tw_attachment_http_staff_multipart_lookup(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid) is not null then raise exception 'Premature receipt';end if;
 begin perform public.tw_attachment_http_staff_multipart_commit(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,attempt,obj,dst,fingerprint,'talaworks_managed',provider,5000001,repeat('d',64),expiry);raise exception 'Wrong readback accepted';exception when insufficient_privilege then null;end;
 p:=public.tw_attachment_http_staff_multipart_commit(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid,attempt,obj,dst,fingerprint,'talaworks_managed',provider,5000001,digest,expiry);
 if p->>'revision' is distinct from '2' or p->>'bytes' is distinct from '5000001' or p->>'draftId' is distinct from 'a0000000-0000-4000-8000-000000000001' or p->>'attachmentId' is null or public.tw_attachment_http_staff_multipart_lookup(a,sa,m,sub,'a0000000-0000-4000-8000-000000000001'::uuid,res,1,1,sid) is distinct from p then raise exception 'Commit/lookup mismatch';end if;
 if current_setting('request.jwt.claims')<>original or coalesce(current_setting('tw.runtime_destinations',true),'')<>'' or coalesce(current_setting('tw.http_machine_claims',true),'')<>'' then raise exception 'Context not restored';end if;
end $t$;
reset role;
reset session authorization;
do $$begin
 if (select count(*) from tw_identity.approval_output_reservations where committed_at is not null)<>1 or tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>5000001 then raise exception 'Multipart commit or charge mismatch';end if;
end $$;
rollback;
select 'REAL D2 HTTP STAFF MULTIPART FIXTURE PASSED' as result;
