\set ON_ERROR_STOP on
begin;
insert into tw_attachment_http_private.registry values
('transfer','10000000-0000-4000-8000-000000000011',true),
('cleanup','10000000-0000-4000-8000-000000000013',true);
do $$begin
 if has_function_privilege('authenticated','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE') or has_function_privilege('tw_attachment_http_transfer','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE') or has_table_privilege('supabase_auth_admin','tw_attachment_http_private.registry','SELECT') then raise exception 'Hook permission boundary';end if;
end $$;
set local role supabase_auth_admin;
do $t$
declare c jsonb; e jsonb; out_c jsonb; n bigint:=floor(extract(epoch from statement_timestamp()))::bigint;
begin
 c:=jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','authenticated','sub','10000000-0000-4000-8000-000000000011','session_id','10000000-0000-4000-8000-000000000012','is_anonymous',false,'iat',n,'exp',n+3600,'user_metadata',jsonb_build_object('role','service_role'));
 e:=jsonb_build_object('user_id',c->>'sub','claims',c,'authentication_method','password');
 out_c:=tw_attachment_http_private.issue_machine_claims(e)->'claims';
 if out_c->>'role'<>'tw_attachment_http_transfer' or (out_c->>'exp')::bigint<>n+300 or out_c-'role'-'exp' is distinct from c-'role'-'exp' then raise exception 'Wrong transfer claims';end if;
 c:=c||jsonb_build_object('sub','10000000-0000-4000-8000-000000000013','session_id','10000000-0000-4000-8000-000000000014','exp',n+120);
 out_c:=tw_attachment_http_private.issue_machine_claims(jsonb_build_object('user_id',c->>'sub','claims',c,'authentication_method','token_refresh'))->'claims';
 if out_c->>'role'<>'tw_attachment_http_cleanup' or (out_c->>'exp')::bigint<>n+120 then raise exception 'Wrong cleanup claims';end if;
 c:=c||jsonb_build_object('sub','00000000-0000-4000-8000-000000000002','session_id','10000000-0000-4000-8000-000000000002','exp',n+3600);
 if tw_attachment_http_private.issue_machine_claims(jsonb_build_object('user_id',c->>'sub','claims',c,'authentication_method','password'))->'claims' is distinct from c then raise exception 'Ordinary claims modified';end if;
 begin perform tw_attachment_http_private.issue_machine_claims(jsonb_build_object('user_id',c->>'sub','claims',c||'{"role":"tw_attachment_http_transfer"}'::jsonb,'authentication_method','password'));raise exception 'Unregistered machine admitted';exception when insufficient_privilege then null;end;
 begin perform tw_attachment_http_private.issue_machine_claims(e||'{"authentication_method":"recovery"}'::jsonb);raise exception 'Recovery granted machine';exception when insufficient_privilege then null;end;
 begin perform tw_attachment_http_private.issue_machine_claims(e||jsonb_build_object('claims',(e->'claims')||'{"is_anonymous":true}'::jsonb));raise exception 'Anonymous machine';exception when insufficient_privilege then null;end;
end $t$;
reset role;
update tw_attachment_http_private.registry set enabled=false where purpose='transfer';
set local role supabase_auth_admin;
do $t$
declare n bigint:=floor(extract(epoch from statement_timestamp()))::bigint;
begin
 begin perform tw_attachment_http_private.issue_machine_claims(jsonb_build_object('user_id','10000000-0000-4000-8000-000000000011','authentication_method','password','claims',jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','authenticated','sub','10000000-0000-4000-8000-000000000011','session_id','10000000-0000-4000-8000-000000000012','is_anonymous',false,'iat',n,'exp',n+3600)));raise exception 'Disabled machine issued claims';exception when insufficient_privilege then null;end;
end $t$;
reset role;
rollback;
select 'MACHINE TOKEN HOOK FIXTURE PASSED' as result;
