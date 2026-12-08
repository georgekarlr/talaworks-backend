-- Included by the real-domain regression after a real HTTP applicant submit.
-- All rows, role memberships, gate changes and synthetic provider evidence
-- are within its disposable transaction, which is rolled back by the caller.
do $$declare r text;f regprocedure;begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
 foreach f in array array['public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)'::regprocedure,'tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)'::regprocedure] loop
  foreach r in array array['anon','authenticated','service_role','tw_attachment_http_cleanup','tw_attachment_http_transfer'] loop
   if has_function_privilege(r,f,'EXECUTE') is distinct from (r='tw_attachment_http_transfer') then raise exception 'Staff output RPC ACL mismatch % %',r,f;end if;
  end loop;
 end loop;
 foreach f in array array['tw_identity.require_staff_output_runtime()'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.approve_and_release_output(uuid,integer,integer,text,boolean)'::regprocedure,'tw_attachment_http_private.lifecycle_preflight(uuid[])'::regprocedure] loop
  if has_function_privilege('tw_attachment_http_transfer',f,'EXECUTE') or has_function_privilege('tw_attachment_http_cleanup',f,'EXECUTE') then raise exception 'Direct staff domain grant %',f;end if;
 end loop;
end $$;
-- Keep the existing verified machine claims across fixture-only staff setup.
select set_config('tw.fixture_machine_claims',current_setting('request.jwt.claims'),true);
update tw_identity.data_intake_gate set approval_output_enabled=true,approval_output_downloads_enabled=true where singleton;
-- Real start-review domain transition, with a verified synthetic staff session.
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001","is_anonymous":false}',true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
select tw_identity.data_staff_command('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000001',3,'start_review','');
select set_config('request.jwt.claims',current_setting('tw.fixture_machine_claims'),true);
select set_config('request.jwt.claim.sub','',true);
set session authorization authenticator;
set local role tw_attachment_http_transfer;
do $t$
declare a uuid:='00000000-0000-4000-8000-000000000001';s uuid:='10000000-0000-4000-8000-000000000001';sub uuid:='80000000-0000-4000-8000-000000000001';m jsonb:='[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';
begin
 begin perform public.tw_attachment_http_staff_output_page(a,s,m,sub,4,null,true,null,10);raise exception 'Disabled staff gate bypassed';exception when insufficient_privilege then null;end;
end $t$;
reset role;
reset session authorization;
update tw_identity.data_intake_gate set staff_output_pages_enabled=true where singleton;
set session authorization authenticator;
set local role tw_attachment_http_transfer;
do $t$
declare a uuid:='00000000-0000-4000-8000-000000000001';s uuid:='10000000-0000-4000-8000-000000000001';
 manager uuid:='00000000-0000-4000-8000-000000000003';ms uuid:='10000000-0000-4000-8000-000000000003';
 applicant uuid:='00000000-0000-4000-8000-000000000002';aps uuid:='10000000-0000-4000-8000-000000000002';
 sub uuid:='80000000-0000-4000-8000-000000000001';m jsonb:='[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';
 original text:=current_setting('request.jwt.claims');v jsonb;d uuid;
begin
 v:=public.tw_attachment_http_staff_output_page(a,s,m,sub,4,null,true,null,10);
 if v->'summary'->>'policy'<>'required_files' or v->'summary'->'draftId' is distinct from 'null'::jsonb or not (v->'allowedCommands' ? 'create') then raise exception 'Initial page mismatch %',v;end if;
 begin perform public.tw_attachment_http_staff_output_page(applicant,aps,m,sub,4,null,true,null,10);raise exception 'Applicant obtained staff output';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_staff_output_page(a,aps,m,sub,4,null,true,null,10);raise exception 'Mismatched session accepted';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_staff_output_page(a,s,jsonb_set(m,'{0,fingerprint}',to_jsonb(repeat('f',64))),sub,4,null,true,null,10);raise exception 'Wrong manifest accepted';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_staff_output_page(a,s,m,gen_random_uuid(),4,null,true,null,10);raise exception 'Foreign case read';exception when insufficient_privilege then null;end;
 begin perform public.tw_attachment_http_staff_output_page(a,s,m,sub,3,null,true,null,10);raise exception 'Stale case page';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_staff_output_page(a,s,m,sub,4,null,true,null,101);raise exception 'Unbounded page';exception when invalid_parameter_value then null;end;
 begin perform public.tw_attachment_http_staff_output_command(applicant,aps,m,sub,4,'{"kind":"create","caseRevision":4}');raise exception 'Applicant created output';exception when insufficient_privilege then null;end;
 v:=public.tw_attachment_http_staff_output_command(a,s,m,sub,4,'{"kind":"create","caseRevision":4}');
 d:=(v->>'draftId')::uuid;
 if d is null or v->>'revision'<>'1' or v->>'caseRevision'<>'4' then raise exception 'Create receipt mismatch %',v;end if;
 begin perform public.tw_attachment_http_staff_output_page(a,s,m,sub,4,2,false,null,10);raise exception 'Stale draft page';exception when serialization_failure then null;end;
 begin perform public.tw_attachment_http_staff_output_command(manager,ms,m,sub,4,jsonb_build_object('kind','take_over','draftId',d,'caseRevision',4,'revision',1,'confirm',false));raise exception 'Unconfirmed takeover';exception when invalid_parameter_value then null;end;
 v:=public.tw_attachment_http_staff_output_command(manager,ms,m,sub,4,jsonb_build_object('kind','take_over','draftId',d,'caseRevision',4,'revision',1,'confirm',true));
 if v->>'revision'<>'2' then raise exception 'Takeover receipt mismatch';end if;
 begin perform public.tw_attachment_http_staff_output_command(manager,ms,m,sub,4,jsonb_build_object('kind','approve_release','draftId',d,'caseRevision',4,'revision',2,'reason','Fixture approval','confirm',true));raise exception 'Empty required output released';exception when serialization_failure then null;end;
 if current_setting('request.jwt.claims')<>original or coalesce(current_setting('tw.runtime_destinations',true),'')<>'' or coalesce(current_setting('tw.http_machine_claims',true),'')<>'' or coalesce(current_setting('request.jwt.claim.sub',true),'')<>'' then raise exception 'Staff context not restored';end if;
 perform set_config('tw.fixture_output_draft',d::text,true);
end $t$;
reset role;
reset session authorization;
-- Fixture-only staging through existing real private domain functions.
-- Staff transfer HTTP wrappers are a separate increment. No provider I/O.
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003","is_anonymous":false}',true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',true);
select set_config('tw.runtime_destinations','[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]',true);
do $t$
declare d uuid:=current_setting('tw.fixture_output_draft')::uuid;r jsonb;c jsonb;v jsonb;rid uuid;
begin
 r:=tw_identity.reserve_output_attachment(d,2,'70000000-0000-4000-8000-000000000002',gen_random_uuid(),100,'application/pdf',repeat('d',64));
 rid:=(r->>'reservationId')::uuid;
 c:=tw_identity.claim_output_attachment(d,rid,2);
 perform tw_identity.record_output_stored(rid,(c->>'attemptId')::uuid,(c->>'objectId')::uuid,'fixture-output-generation');
 v:=tw_identity.commit_verified_output(d,rid,(c->>'attemptId')::uuid,2,(c->>'objectId')::uuid,'fixture-output-generation',100,repeat('d',64),'application/pdf');
 if v->>'revision'<>'3' then raise exception 'Fixture output commit mismatch';end if;
 perform set_config('tw.fixture_output_attachment',v->>'attachmentId',true);
end $t$;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $$begin
 if jsonb_array_length(tw_identity.released_output_list('80000000-0000-4000-8000-000000000001')->'items')<>0 then raise exception 'Premature applicant output exposure';end if;
end $$;
select set_config('request.jwt.claims',current_setting('tw.fixture_machine_claims'),true);
select set_config('request.jwt.claim.sub','',true);
select set_config('tw.runtime_destinations','',true);
set session authorization authenticator;
set local role tw_attachment_http_transfer;
do $t$
declare a uuid:='00000000-0000-4000-8000-000000000003';s uuid:='10000000-0000-4000-8000-000000000003';sub uuid:='80000000-0000-4000-8000-000000000001';d uuid:=current_setting('tw.fixture_output_draft')::uuid;
 m jsonb:='[{"destinationId":"60000000-0000-4000-8000-000000000001","mode":"talaworks_managed","fingerprint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';v jsonb;cmd jsonb:=jsonb_build_object('kind','approve_release','draftId',d,'caseRevision',4,'revision',3,'reason','Fixture approval','confirm',true);
begin
 v:=public.tw_attachment_http_staff_output_page(a,s,m,sub,4,3,false,null,10);
 if v->'summary'->'canReviewRelease' is distinct from 'true'::jsonb or not (v->'allowedCommands' ? 'approve_release') then raise exception 'Committed output not ready %',v;end if;
 begin perform public.tw_attachment_http_staff_output_command(a,s,m,sub,4,jsonb_set(cmd,'{confirm}','false'));raise exception 'Unconfirmed release';exception when invalid_parameter_value then null;end;
 begin perform public.tw_attachment_http_staff_output_command(a,s,m,sub,4,jsonb_set(cmd,'{revision}','2'));raise exception 'Stale release';exception when serialization_failure then null;end;
 v:=public.tw_attachment_http_staff_output_command(a,s,m,sub,4,cmd);
 if v->'released' is distinct from 'true'::jsonb or v->>'caseRevision'<>'5' or v->>'revision'<>'3' then raise exception 'Release receipt mismatch %',v;end if;
 begin perform public.tw_attachment_http_staff_output_command(a,s,m,sub,4,cmd);raise exception 'Duplicate release accepted';exception when serialization_failure then null;end;
 v:=public.tw_attachment_http_staff_output_page(a,s,m,sub,5,3,false,null,10);
 if v->'summary'->'released' is distinct from 'true'::jsonb or jsonb_array_length(v->'allowedCommands')<>0 or v->'items'->0->'canRemove' is distinct from 'false'::jsonb then raise exception 'Released staff projection mismatch %',v;end if;
end $t$;
reset role;
reset session authorization;
do $$begin
 if (select count(*) from tw_identity.approval_output_releases where submission_id='80000000-0000-4000-8000-000000000001')<>1 or (select state from tw_identity.data_case_workflow where submission_id='80000000-0000-4000-8000-000000000001')<>'approved' or (select revision from tw_identity.data_submissions where id='80000000-0000-4000-8000-000000000001')<>5 or tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>800 then raise exception 'Atomic approval invariant failed';end if;
end $$;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $$declare v jsonb;begin
 v:=tw_identity.released_output_list('80000000-0000-4000-8000-000000000001');
 if jsonb_array_length(v->'items')<>1 or v->'items'->0->>'attachmentId'<>current_setting('tw.fixture_output_attachment') then raise exception 'Released applicant projection mismatch %',v;end if;
end $$;
select 'REAL D2 HTTP STAFF OUTPUT FIXTURE PASSED' as result;
