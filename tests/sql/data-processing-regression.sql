\set ON_ERROR_STOP on
-- Run only in disposable database after C2, C3 directory/settings and D1 candidates.
begin;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'data'||i||'@example.invalid',now() from generate_series(1,3) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,3) i;
insert into tw_identity.principals(id) select id from auth.users;
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users;
insert into tw_identity.organizations(id,name,owner_id) values ('20000000-0000-4000-8000-000000000001','Data fixture','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',true);
insert into tw_identity.groups(id,org_id,name,owner_id,status) values ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Data group','00000000-0000-4000-8000-000000000001','paused');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','Owner');
insert into tw_identity.group_intake_settings(org_id,group_id,instructions,metadata_fields,eligibility_mode) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','Fixture instructions','[{"id":"40000000-0000-4000-8000-000000000001","label":"Amount","type":"number","required":true}]','allowlist');
insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001');
-- Reuse the data-intake fixture, with a separate reviewer and explicit group role.
insert into tw_identity.memberships(org_id,principal_id) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003','Processor');
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where ((n.nspname='public' and p.proname in ('tw_d1_intake_control','tw_d1_set_intake','tw_d1_received','tw_d1_staff_detail','tw_d1_staff_command','tw_d1_my_history')) or (n.nspname='tw_identity' and p.proname in ('require_data_processing','data_intake_control','data_set_intake','data_staff_role','data_case_public_history','data_case_state','data_staff_list','data_staff_detail','data_staff_command','data_my_history','data_repeat_check'))) and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('data_case_workflow','data_case_events') and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D1 processing service role boundary failed';end if;
 end if;
end $$;
update tw_identity.data_intake_gate set enabled=true where singleton;
set local role authenticated;
do $$begin
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
 begin perform public.tw_d1_intake_control('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001');raise exception 'Processing gate bypass';exception when insufficient_privilege then null;end;
end $$;
reset role;
update tw_identity.data_intake_gate set processing_enabled=true where singleton;
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001'; k uuid:='50000000-0000-4000-8000-000000000001';
 draft uuid; r jsonb; receipt text; owner_claim text:='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}'; applicant_claim text:='{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}'; processor_claim text:='{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}';
begin
 perform set_config('request.jwt.claims',owner_claim,true);
 begin perform public.tw_d1_set_intake(org,grp,1,'open',true);raise exception 'Opened unpublished form';exception when insufficient_privilege then null;end;
 perform public.tw_d1_publish_rules(org,grp,1,'after_closure');
 begin perform public.tw_d1_set_intake(org,grp,2,'open',false);raise exception 'Missing confirmation accepted';exception when invalid_parameter_value then null;end;
 r:=public.tw_d1_set_intake(org,grp,2,'open',true);
 if r->>'status'<>'active' then raise exception 'Open failed';end if;
 begin perform public.tw_d1_publish_rules(org,grp,3,'concurrent');raise exception 'Published while open';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',applicant_claim,true);
 draft:=(public.tw_d1_create_draft(org,grp,1,k)->>'submissionId')::uuid;
 perform public.tw_d1_draft_command(draft,1,'save','{"40000000-0000-4000-8000-000000000001":0}');
 r:=public.tw_d1_draft_command(draft,2,'submit',null);receipt:=r->>'receiptId';
 begin perform public.tw_d1_staff_detail(org,grp,draft);raise exception 'Applicant read staff projection';exception when insufficient_privilege then null;end;
 begin perform public.tw_d1_create_draft(org,grp,1,'50000000-0000-4000-8000-000000000002');raise exception 'Repeat before closure';exception when serialization_failure then null;end;
 perform set_config('request.jwt.claims',processor_claim,true);
 if jsonb_array_length(public.tw_d1_received(org)->'items')<>1 then raise exception 'Received list failed';end if;
 r:=public.tw_d1_staff_command(org,grp,draft,3,'start_review','');
 if r->'workflow'->>'state'<>'in_review' then raise exception 'Review failed';end if;
 begin perform public.tw_d1_staff_command(org,grp,draft,4,'approve','Reviewed');raise exception 'Processor approved';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',owner_claim,true);
 begin perform public.tw_d1_staff_command(org,grp,draft,4,'close','Done');raise exception 'Closed without decision';exception when insufficient_privilege then null;end;
 perform public.tw_d1_staff_command(org,grp,draft,4,'approve','Reviewed');
 r:=public.tw_d1_staff_command(org,grp,draft,5,'close','Done');
 if r->'workflow'->>'state'<>'closed' or r->'workflow'->>'decision'<>'approved' or r->'submission'->>'receiptId'<>receipt or jsonb_array_length(r->'workflow'->'history')<>3 then raise exception 'Closure or receipt preservation failed';end if;
 perform public.tw_d1_set_intake(org,grp,3,'pause',true);
 perform set_config('request.jwt.claims',applicant_claim,true);
 r:=public.tw_d1_my_history(draft);
 if r->'workflow'->>'state'<>'closed' or r->'workflow'->'history'->0 ? 'actorId' then raise exception 'Applicant history failed';end if;
 begin perform public.tw_d1_create_draft(org,grp,1,'50000000-0000-4000-8000-000000000002');raise exception 'Paused intake accepted draft';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',owner_claim,true);
 perform public.tw_d1_set_intake(org,grp,4,'open',true);
 perform set_config('request.jwt.claims',applicant_claim,true);
 r:=public.tw_d1_create_draft(org,grp,1,'50000000-0000-4000-8000-000000000002');
 if r->>'status'<>'draft' then raise exception 'Repeat after closure failed';end if;
end $$;
reset role;
rollback;
