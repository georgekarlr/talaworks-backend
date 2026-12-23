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
update tw_identity.data_intake_gate set enabled=true,processing_enabled=true where singleton;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
select public.tw_d1_publish_rules('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'concurrent');
reset role;
-- The sought record is older than both 100-item lists.
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,
 created_at,submitted_at,receipt_id,metadata_values)
select ('60000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
 '20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),'submitted',
 now()-i*interval '1 hour',now()-i*interval '1 hour',
 ('70000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'{"private":"answer"}'
 from generate_series(1,201) i;
do $$begin
 if has_function_privilege('anon','public.tw_d1_receipt_lookup(uuid,uuid)','EXECUTE')
 or has_function_privilege('anon','tw_identity.data_receipt_lookup(uuid,uuid)','EXECUTE')
 then raise exception 'Anonymous receipt access';end if;
end $$;
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001';
 receipt uuid:='70000000-0000-4000-8000-000000000201'; sid uuid:='60000000-0000-4000-8000-000000000201';
 expected jsonb:=jsonb_build_object('match',jsonb_build_object('organizationId',org,'groupId',grp,'receiptId',receipt,'submissionId',sid));
 missing jsonb:='{"match":null}';
begin
 if public.tw_d1_receipt_lookup(receipt,null) is distinct from missing
  or public.tw_d1_receipt_lookup(receipt,org) is distinct from expected then raise exception 'Owner scope mismatch';end if;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
 if public.tw_d1_receipt_lookup(receipt,null) is distinct from expected
  or public.tw_d1_receipt_lookup(gen_random_uuid(),null) is distinct from missing
  or public.tw_d1_receipt_lookup(receipt,org) is distinct from missing
  or public.tw_d1_my_list()::text like '%'||receipt::text||'%'
 then raise exception 'Applicant lookup failed';end if;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 if public.tw_d1_receipt_lookup(receipt,org) is distinct from expected
  or public.tw_d1_receipt_lookup(receipt,gen_random_uuid()) is distinct from missing
  or public.tw_d1_receipt_lookup(receipt,null) is distinct from missing
  or public.tw_d1_receipt_lookup(gen_random_uuid(),org) is distinct from missing
  or public.tw_d1_received(org)::text like '%'||receipt::text||'%'
 then raise exception 'Staff lookup failed';end if;
end $$;
reset role;
delete from tw_identity.group_grants where principal_id='00000000-0000-4000-8000-000000000003';
set local role authenticated;
do $$begin
 if public.tw_d1_receipt_lookup('70000000-0000-4000-8000-000000000201','20000000-0000-4000-8000-000000000001')
   is distinct from '{"match":null}'::jsonb then raise exception 'Revoked grant allowed';end if;
end $$;
reset role;
update tw_identity.data_intake_gate set processing_enabled=false;
set local role authenticated;
do $$begin
 begin perform public.tw_d1_receipt_lookup(gen_random_uuid(),gen_random_uuid());raise exception 'Processing disabled';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
 if public.tw_d1_receipt_lookup('70000000-0000-4000-8000-000000000201',null)->'match' is not distinct from 'null'::jsonb then raise exception 'Personal read requires processing';end if;
end $$;
reset role;
update tw_identity.data_intake_gate set enabled=false;
set local role authenticated;
do $$begin
 begin perform public.tw_d1_receipt_lookup(gen_random_uuid(),null);raise exception 'Intake disabled';exception when insufficient_privilege then null;end;
end $$;
rollback;
