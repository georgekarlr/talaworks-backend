-- Disposable real-domain single-file cleanup; synthetic provider facts only.
\set ON_ERROR_STOP on
begin;
\ir multipart-fixture.sql
grant tw_attachment_http_transfer,tw_attachment_http_cleanup to authenticator;
insert into tw_attachment_http_private.registry values
('transfer','10000000-0000-4000-8000-000000000011',true),
('cleanup','10000000-0000-4000-8000-000000000013',true);
do $$declare f regprocedure;r text;begin
 foreach f in array array['public.tw_attachment_http_cleanup_applicant_target(uuid,uuid,text,text)'::regprocedure,'public.tw_attachment_http_cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'public.tw_attachment_http_cleanup_output_target(uuid,uuid,text,text)'::regprocedure,'public.tw_attachment_http_cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text)'::regprocedure,'tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text)'::regprocedure,'tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure] loop
  foreach r in array array['anon','authenticated','service_role','tw_attachment_http_transfer','tw_attachment_http_cleanup'] loop
   if has_function_privilege(r,f,'EXECUTE') is distinct from (r='tw_attachment_http_cleanup') then raise exception 'Cleanup ACL mismatch % %',r,f;end if;
  end loop;
 end loop;
 if has_function_privilege('tw_attachment_http_cleanup','tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)','EXECUTE') or has_function_privilege('tw_attachment_http_cleanup','tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)','EXECUTE') then raise exception 'Direct finish grant';end if;
end $$;
-- Existing canonical domain operations seed two pending removals.
do $t$
declare sub uuid:='80000000-0000-4000-8000-000000000001';d uuid:='a0000000-0000-4000-8000-000000000001';r jsonb;c jsonb;rid uuid;
begin
 r:=tw_identity.service_reserve_attachment(sub,1,'70000000-0000-4000-8000-000000000001',gen_random_uuid(),100,'application/pdf',repeat('b',64));rid:=(r->>'reservationId')::uuid;
 c:=tw_identity.claim_attachment_transfer(rid,1);
 perform tw_identity.record_attachment_stored(rid,(c->>'attemptId')::uuid,(c->>'objectId')::uuid,'fixture-applicant-generation');
 perform tw_identity.commit_verified_attachment(rid,(c->>'attemptId')::uuid,1,(c->>'objectId')::uuid,'fixture-applicant-generation',100,repeat('b',64),'application/pdf');
 perform tw_identity.request_attachment_removal(sub,rid,2,true);
 perform set_config('tw.fixture_cleanup_applicant',rid::text,true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
 r:=tw_identity.reserve_output_attachment(d,1,'70000000-0000-4000-8000-000000000002',gen_random_uuid(),200,'application/pdf',repeat('c',64));rid:=(r->>'reservationId')::uuid;
 c:=tw_identity.claim_output_attachment(d,rid,1);
 perform tw_identity.record_output_stored(rid,(c->>'attemptId')::uuid,(c->>'objectId')::uuid,'fixture-output-generation');
 perform tw_identity.commit_verified_output(d,rid,(c->>'attemptId')::uuid,1,(c->>'objectId')::uuid,'fixture-output-generation',200,repeat('c',64),'application/pdf');
 perform tw_identity.request_output_cleanup(d,rid,2);
 perform set_config('tw.fixture_cleanup_output',rid::text,true);
end $t$;
do $$begin
 if tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>300 then raise exception 'Premature quota release';end if;
end $$;
-- Cleanup stays independently available after intake/transfer disablement.
update tw_identity.data_intake_gate set enabled=false,processing_enabled=false,attachment_reservations_enabled=false,attachment_transfers_enabled=false where singleton;
select set_config('tw.runtime_destinations','',true);
set session authorization authenticator;
set local role tw_attachment_http_cleanup;
select set_config('request.jwt.claims',jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','tw_attachment_http_cleanup','sub','10000000-0000-4000-8000-000000000013','session_id','10000000-0000-4000-8000-000000000014','is_anonymous',false,'iat',floor(extract(epoch from statement_timestamp()))::bigint,'exp',floor(extract(epoch from statement_timestamp()))::bigint+240)::text,true);
do $t$
declare a uuid:=current_setting('tw.fixture_cleanup_applicant')::uuid;o uuid:=current_setting('tw.fixture_cleanup_output')::uuid;dst uuid:='60000000-0000-4000-8000-000000000001';fp text:=repeat('a',64);x jsonb;y jsonb;
begin
 begin perform public.tw_attachment_http_cleanup_applicant_target(a,dst,repeat('f',64),'talaworks_managed');raise exception 'Wrong fingerprint accepted';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_cleanup_output_target(a,dst,fp,'talaworks_managed');raise exception 'Wrong domain accepted';exception when insufficient_privilege then null;end;
 x:=public.tw_attachment_http_cleanup_applicant_target(a,dst,fp,'talaworks_managed');y:=public.tw_attachment_http_cleanup_output_target(o,dst,fp,'talaworks_managed');
 if x->>'generation'<>'fixture-applicant-generation' or y->>'generation'<>'fixture-output-generation' then raise exception 'Target mismatch';end if;
 begin perform public.tw_attachment_http_cleanup_applicant_finish(a,(x->>'cleanupKey')::uuid,(x->>'objectId')::uuid,'wrong',dst,fp,'talaworks_managed');raise exception 'Wrong generation released';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_cleanup_output_finish(o,gen_random_uuid(),(y->>'objectId')::uuid,y->>'generation',dst,fp,'talaworks_managed');raise exception 'Wrong cleanup key released';exception when insufficient_privilege then null;end;
 if public.tw_attachment_http_cleanup_applicant_finish(a,(x->>'cleanupKey')::uuid,(x->>'objectId')::uuid,x->>'generation',dst,fp,'talaworks_managed') is distinct from true or public.tw_attachment_http_cleanup_output_finish(o,(y->>'cleanupKey')::uuid,(y->>'objectId')::uuid,y->>'generation',dst,fp,'talaworks_managed') is distinct from true then raise exception 'Cleanup finish failed';end if;
 if public.tw_attachment_http_cleanup_applicant_finish(a,(x->>'cleanupKey')::uuid,(x->>'objectId')::uuid,x->>'generation',dst,fp,'talaworks_managed') is distinct from true or public.tw_attachment_http_cleanup_output_finish(o,(y->>'cleanupKey')::uuid,(y->>'objectId')::uuid,y->>'generation',dst,fp,'talaworks_managed') is distinct from true then raise exception 'Exact replay failed';end if;
end $t$;
reset role;
reset session authorization;
do $$begin
 if tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>0 or (select count(*) from tw_identity.attachment_reservations where released_at is not null)<>1 or (select count(*) from tw_identity.approval_output_reservations where released_at is not null)<>1 then raise exception 'Cleanup accounting mismatch';end if;
end $$;
rollback;
select 'REAL D2 HTTP SINGLE CLEANUP FIXTURE PASSED' as result;
