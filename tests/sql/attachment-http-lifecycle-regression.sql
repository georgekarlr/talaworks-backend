-- Real D2 lifecycle functions with synthetic PostgREST and storage evidence.
\set ON_ERROR_STOP on
begin;
grant tw_attachment_http_transfer,tw_attachment_http_cleanup to authenticator;
insert into tw_attachment_http_private.registry values
('transfer','10000000-0000-4000-8000-000000000011',true),
('cleanup','10000000-0000-4000-8000-000000000013',true);
update tw_identity.groups set status='paused' where id='30000000-0000-4000-8000-000000000001';
delete from tw_identity.data_submissions where id='80000000-0000-4000-8000-000000000001';
do $$begin
 if has_function_privilege('authenticated','public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid)','EXECUTE') or has_function_privilege('tw_attachment_http_cleanup','public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid)','EXECUTE') or has_function_privilege('tw_attachment_http_transfer','tw_identity.attachment_runtime_preflight(uuid[])','EXECUTE') or has_function_privilege('tw_attachment_http_transfer','tw_attachment_http_private.lifecycle_preflight(uuid[])','EXECUTE') or has_function_privilege('tw_attachment_http_transfer','tw_attachment_http_private.machine_claims_ok(text,jsonb)','EXECUTE') or has_function_privilege('tw_attachment_http_transfer','tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])','EXECUTE') then raise exception 'Lifecycle ACL failed';end if;
 if tw_identity.attachment_runtime_preflight(array['60000000-0000-4000-8000-000000000001'::uuid]) then raise exception 'Legacy admin preflight bypass';end if;
end $$;
set session authorization authenticator;
set local role tw_attachment_http_transfer;
select set_config('request.jwt.claims',jsonb_build_object('iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1','aud','authenticated','role','tw_attachment_http_transfer','sub','10000000-0000-4000-8000-000000000011','session_id','10000000-0000-4000-8000-000000000012','is_anonymous',false,'iat',floor(extract(epoch from statement_timestamp()))::bigint,'exp',floor(extract(epoch from statement_timestamp()))::bigint+240)::text,true);
do $t$
declare
 owner_id uuid:='00000000-0000-4000-8000-000000000001'; owner_session uuid:='10000000-0000-4000-8000-000000000001';
 applicant uuid:='00000000-0000-4000-8000-000000000002'; applicant_session uuid:='10000000-0000-4000-8000-000000000002';
 manager uuid:='00000000-0000-4000-8000-000000000003'; manager_session uuid:='10000000-0000-4000-8000-000000000003';
 org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001'; key uuid:=gen_random_uuid();
 m jsonb:='[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';
 v jsonb; rev integer; draft uuid; original text:=current_setting('request.jwt.claims');
begin
 v:=public.tw_attachment_http_file_control(owner_id,owner_session,m,org,grp);
 if v->>'intakeMode'<>'files' or v->>'status'<>'paused' or v->'canOpen' is distinct from 'true'::jsonb then raise exception 'Control mismatch %',v;end if;
 rev:=(v->>'revision')::integer;
 begin perform public.tw_attachment_http_file_open(manager,manager_session,m,org,grp,rev);raise exception 'Manager opened';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_file_open(owner_id,owner_session,m,org,grp,rev+1);raise exception 'Stale open';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_file_control(owner_id,owner_session,'[]',org,grp);raise exception 'Empty manifest accepted';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_file_control(applicant,applicant_session,m,org,grp);raise exception 'Applicant control';exception when insufficient_privilege then null;end;
 v:=public.tw_attachment_http_file_open(owner_id,owner_session,m,org,grp,rev);
 if v->>'status'<>'active' then raise exception 'Open failed';end if;
 v:=public.tw_attachment_http_file_form(applicant,applicant_session,m,org,grp);
 if v->>'version'<>'1' or jsonb_array_length(v->'attachmentSlots')<>1 then raise exception 'File form mismatch';end if;
 v:=public.tw_attachment_http_file_create(applicant,applicant_session,m,org,grp,1,key);draft:=(v->>'submissionId')::uuid;
 if draft is null or v->>'intakeMode'<>'files' or public.tw_attachment_http_file_create(applicant,applicant_session,m,org,grp,1,key)->>'submissionId'<>draft::text then raise exception 'Draft or replay mismatch';end if;
 begin perform public.tw_attachment_http_file_create(applicant,applicant_session,m,org,grp,1,gen_random_uuid());raise exception 'Duplicate draft';exception when serialization_failure then null;end;
 v:=public.tw_attachment_http_file_command(applicant,applicant_session,m,draft,1,'save','{"40000000-0000-4000-8000-000000000001":42}');
 if v->>'revision'<>'2' then raise exception 'Save failed';end if;
 begin perform public.tw_attachment_http_file_command(applicant,applicant_session,m,draft,1,'save','{}');raise exception 'Stale save';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_file_command(applicant,applicant_session,m,draft,2,'submit',null);raise exception 'Missing required attachment accepted';exception when invalid_parameter_value then null;end;
 if current_setting('request.jwt.claims')<>original or coalesce(current_setting('tw.runtime_destinations',true),'')<>'' or coalesce(current_setting('tw.http_machine_claims',true),'')<>'' then raise exception 'Context not restored';end if;
end $t$;
reset role;
reset session authorization;
update tw_identity.data_intake_gate set file_lifecycle_enabled=false where singleton;
set session authorization authenticator;
set local role tw_attachment_http_transfer;
do $t$
begin
 begin perform public.tw_attachment_http_file_control('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001');raise exception 'Disabled lifecycle accepted';exception when insufficient_privilege then null;end;
end $t$;
reset role;
reset session authorization;
rollback;
select 'REAL D2 HTTP FILE LIFECYCLE FIXTURE PASSED' as result;
