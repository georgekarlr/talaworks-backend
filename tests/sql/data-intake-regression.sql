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
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where ((n.nspname='public' and p.proname in ('tw_d1_publish_rules','tw_d1_data_form','tw_d1_create_draft','tw_d1_my_submission','tw_d1_my_list','tw_d1_draft_command')) or (n.nspname='tw_identity' and p.proname in ('require_data_intake','publish_data_rules','data_rule_for_applicant','data_form','validate_data_values','data_submission_projection','data_repeat_check','data_create_draft','data_my_submission','data_my_list','data_draft_command'))) and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('data_intake_gate','intake_rule_versions','data_submissions') and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D1 service role boundary failed';end if;
 end if;
end $$;
set local role authenticated;
do $$begin
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
 begin perform public.tw_d1_publish_rules('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'no_repeat');raise exception 'Disabled gate bypass';exception when insufficient_privilege then null;end;
end $$;
reset role;
update tw_identity.data_intake_gate set enabled=true where singleton;
set local role authenticated;
do $$declare r jsonb;begin
 r:=public.tw_d1_publish_rules('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'no_repeat');
 if (r->>'version')::int<>1 or (r->>'intakeOpened')::boolean then raise exception 'Publication failed';end if;
end $$;
reset role;
do $$begin
 if (select status from tw_identity.groups where id='30000000-0000-4000-8000-000000000001')<>'paused' then raise exception 'Publishing activated group';end if;
end $$;
-- Fixture-only activation, not an app command.
update tw_identity.groups set status='active' where id='30000000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001'; k uuid:='50000000-0000-4000-8000-000000000001'; draft uuid; r jsonb; receipt text;
begin
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
 r:=public.tw_d1_create_draft(org,grp,1,k);draft:=(r->>'submissionId')::uuid;
 if r->>'status'<>'draft' or r->>'receiptId' is not null then raise exception 'Draft fabricated receipt';end if;
 if public.tw_d1_create_draft(org,grp,1,k)->>'submissionId'<>draft::text then raise exception 'Draft replay mismatch';end if;
 begin perform public.tw_d1_draft_command(draft,1,'submit',null);raise exception 'Empty required form accepted';exception when invalid_parameter_value then null;end;
 r:=public.tw_d1_draft_command(draft,1,'save','{"40000000-0000-4000-8000-000000000001":0}');
 if (r->>'revision')::int<>2 then raise exception 'Revision not advanced';end if;
 begin perform public.tw_d1_draft_command(draft,1,'submit',null);raise exception 'Stale revision accepted';exception when serialization_failure then null;end;
 r:=public.tw_d1_draft_command(draft,2,'submit',null);receipt:=r->>'receiptId';
 if receipt is null or r->>'status'<>'submitted' then raise exception 'Missing receipt';end if;
 if public.tw_d1_draft_command(draft,2,'submit',null)->>'receiptId'<>receipt then raise exception 'Receipt replay mismatch';end if;
 begin perform public.tw_d1_create_draft(org,grp,1,'50000000-0000-4000-8000-000000000002');raise exception 'Repeat bypass';exception when serialization_failure then null;end;
 begin perform public.tw_d1_draft_command(draft,3,'discard',null);raise exception 'Submitted record discarded';exception when serialization_failure then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 begin perform public.tw_d1_my_submission(draft);raise exception 'Other applicant read receipt';exception when insufficient_privilege then null;end;
 begin perform public.tw_d1_data_form(org,grp);raise exception 'Allowlist bypass';exception when insufficient_privilege then null;end;
 if jsonb_array_length(public.tw_d1_my_list()->'items')<>0 then raise exception 'Cross-account list leakage';end if;
end $$;
reset role;
rollback;
