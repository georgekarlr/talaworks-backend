-- Actual versioned D2 SQL, simulated PostgREST context and synthetic provider evidence.
\set ON_ERROR_STOP on
begin;
grant tw_attachment_http_transfer,tw_attachment_http_cleanup to authenticator;
insert into tw_attachment_http_private.registry values
('transfer','10000000-0000-4000-8000-000000000011',true),
('cleanup','10000000-0000-4000-8000-000000000013',true);
-- No direct domain access for the machine; owner gets named functions only.
do $$begin
 if has_function_privilege('authenticated','public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)','EXECUTE') or has_function_privilege('tw_attachment_http_transfer','tw_identity.record_attachment_stored(uuid,uuid,uuid,text)','EXECUTE') then raise exception 'Storage ACL mismatch';end if;
end $$;
set session authorization authenticator;
set local role tw_attachment_http_transfer;
select set_config('request.jwt.claims',jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','tw_attachment_http_transfer','sub','10000000-0000-4000-8000-000000000011','session_id','10000000-0000-4000-8000-000000000012','is_anonymous',false,'iat',floor(extract(epoch from statement_timestamp()))::bigint,'exp',floor(extract(epoch from statement_timestamp()))::bigint+240)::text,true);
do $t$
declare
 a uuid:='00000000-0000-4000-8000-000000000002'; s uuid:='10000000-0000-4000-8000-000000000002';
 sub uuid:='80000000-0000-4000-8000-000000000001'; dst uuid:='60000000-0000-4000-8000-000000000001'; slot uuid:='70000000-0000-4000-8000-000000000001';
 k uuid:='90000000-0000-4000-8000-000000000001'; k2 uuid:='90000000-0000-4000-8000-000000000002';
 m jsonb:=jsonb_build_array(jsonb_build_object('destinationId',dst,'mode','talaworks_managed','fingerprint',repeat('a',64)));
 r jsonb; c jsonb; receipt jsonb; rid uuid; obj uuid; attempt uuid; att uuid;
begin
 if public.tw_attachment_http_transfer_probe() is distinct from true then raise exception 'Machine probe denied';end if;
 begin perform public.tw_attachment_http_reserve(a,s,sub,m,1,slot,k,1025,'application/pdf',repeat('b',64));raise exception 'Slot bound bypassed';exception when invalid_parameter_value then null;end;
 begin perform public.tw_attachment_http_reserve('00000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003',sub,m,1,slot,k,700,'application/pdf',repeat('b',64));raise exception 'Foreign actor reserved';exception when insufficient_privilege then null;end;
 r:=public.tw_attachment_http_reserve(a,s,sub,m,1,slot,k,700,'application/pdf',repeat('b',64));
 rid:=(r->>'reservationId')::uuid;
 if rid is null or r->>'submissionId'<>sub::text or (r->>'bytes')::int<>700 or public.tw_attachment_http_reserve(a,s,sub,m,1,slot,k,700,'application/pdf',repeat('b',64))->>'reservationId'<>rid::text then raise exception 'Reservation or idempotency mismatch';end if;
 begin perform public.tw_attachment_http_reserve(a,s,sub,m,1,slot,k2,325,'application/pdf',repeat('c',64));raise exception 'Quota bypassed';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_reserve(a,s,sub,m,1,slot,k,701,'application/pdf',repeat('b',64));raise exception 'Changed replay accepted';exception when serialization_failure then null;end;
 c:=public.tw_attachment_http_claim(a,s,sub,m,rid,1);obj:=(c->>'objectId')::uuid;attempt:=(c->>'attemptId')::uuid;
 if c->>'destinationId'<>dst::text or obj is null or attempt is null then raise exception 'Claim mismatch';end if;
 begin perform public.tw_attachment_http_claim(a,s,sub,m,rid,1);raise exception 'Duplicate claim';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_commit_verified(a,s,sub,m,dst,rid,attempt,1,obj,'fixture-generation',700,repeat('b',64),'application/pdf');raise exception 'Unstored committed';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_record_stored(gen_random_uuid(),m,dst,rid,attempt,obj,'fixture-generation');raise exception 'Foreign reservation recorded';exception when insufficient_privilege then null;end;
 if public.tw_attachment_http_record_stored(sub,m,dst,rid,attempt,obj,'fixture-generation') is distinct from true or public.tw_attachment_http_record_stored(sub,m,dst,rid,attempt,obj,'fixture-generation') is distinct from true then raise exception 'Record failed';end if;
 begin perform public.tw_attachment_http_record_stored(sub,m,dst,rid,attempt,obj,'wrong-generation');raise exception 'Generation changed';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_commit_verified(a,s,sub,m,dst,rid,attempt,1,obj,'fixture-generation',699,repeat('b',64),'application/pdf');raise exception 'Wrong bytes committed';exception when insufficient_privilege then null;end;
 receipt:=public.tw_attachment_http_commit_verified(a,s,sub,m,dst,rid,attempt,1,obj,'fixture-generation',700,repeat('b',64),'application/pdf');
 att:=(receipt->>'attachmentId')::uuid;
 if att is null or receipt->>'revision'<>'2' or receipt->>'submissionId'<>sub::text then raise exception 'Receipt mismatch';end if;
 begin perform public.tw_attachment_http_commit_verified(a,s,sub,m,dst,rid,attempt,1,obj,'fixture-generation',700,repeat('b',64),'application/pdf');raise exception 'Duplicate commit';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_read_target(a,s,sub,m,att);raise exception 'Draft download allowed';exception when insufficient_privilege then null;end;
 if current_setting('request.jwt.claims')::jsonb->>'role'<>'tw_attachment_http_transfer' or coalesce(current_setting('tw.runtime_destinations',true),'')<>'' then raise exception 'Context not restored';end if;
end $t$;
reset role;
reset session authorization;
-- Check real committed rows, charged bytes and audit after the wrapper.
do $$begin
 if (select count(*) from tw_identity.committed_attachments)<>1 or (select revision from tw_identity.data_submissions where id='80000000-0000-4000-8000-000000000001')<>2 or tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>700 or (select count(*) from tw_identity.audit where event='attachment_committed')<>1 then raise exception 'Real commit invariant failed';end if;
end $$;
-- Fixture submits the already verified draft using existing file command logic.
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
select set_config('tw.runtime_destinations','[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]',true);
select tw_identity.file_draft_command('80000000-0000-4000-8000-000000000001',2,'submit','{}');
-- Store only the opaque fixture attachment identifier in a local GUC.
select set_config('tw.fixture_attachment',(select id::text from tw_identity.committed_attachments),true);
select set_config('tw.runtime_destinations','',true);
set session authorization authenticator;
set local role tw_attachment_http_transfer;
select set_config('request.jwt.claims',jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','tw_attachment_http_transfer','sub','10000000-0000-4000-8000-000000000011','session_id','10000000-0000-4000-8000-000000000012','is_anonymous',false,'iat',floor(extract(epoch from statement_timestamp()))::bigint,'exp',floor(extract(epoch from statement_timestamp()))::bigint+240)::text,true);
do $t$
declare a uuid:='00000000-0000-4000-8000-000000000002';s uuid:='10000000-0000-4000-8000-000000000002';sub uuid:='80000000-0000-4000-8000-000000000001';att uuid:=current_setting('tw.fixture_attachment')::uuid;
 m jsonb:='[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';v jsonb;
begin
 v:=public.tw_attachment_http_read_target(a,s,sub,m,att);
 if v->>'generation'<>'fixture-generation' or v->>'bytes'<>'700' or v->>'sha256'<>repeat('b',64) then raise exception 'Download projection mismatch';end if;
 -- A staff manager is allowed by the existing domain authorization.
 if public.tw_attachment_http_read_target('00000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003',sub,m,att)->>'attachmentId'<>att::text then raise exception 'Staff read denied';end if;
end $t$;
reset role;
reset session authorization;
rollback;
select 'REAL D2 HTTP STORAGE DOMAIN FIXTURE PASSED' as result;
