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
update tw_identity.data_intake_gate set enabled=true where singleton;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
select public.tw_d1_publish_rules('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'concurrent');
reset role;
-- One old draft, with the latest receipt also outside the first page.
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,created_at,status,submitted_at,receipt_id)
select ('60000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
 '20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),case when i=0 then now()-interval '1 day' else now() end,
 case when i=0 then 'draft' else 'submitted' end,
 case when i=201 then now()+interval '1 microsecond' when i>0 then now() end,
 case when i>0 then gen_random_uuid() end from generate_series(0,201) i;
update tw_identity.data_submissions set metadata_values='{"private":"answer"}';
insert into tw_identity.data_submissions(org_id,group_id,applicant_id,rule_version,creation_key,status)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),'discarded');
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001';
 p jsonb; q jsonb; r jsonb; activity jsonb; rows jsonb; i int;
begin
 -- Even the group owner cannot use these reads for someone else's records.
 if public.tw_d1_my_page(null) is distinct from '{"items":[],"nextAfter":null}'::jsonb
  or public.tw_d1_my_activity(org,grp) is distinct from '{"items":[]}'::jsonb then raise exception 'Owner read applicant history';end if;
 begin perform public.tw_d1_my_page('60000000-0000-4000-8000-000000000100');
  raise exception 'Foreign boundary accepted';exception when serialization_failure then null;end;

 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
 p:=public.tw_d1_my_page(null);
 q:=public.tw_d1_my_page((p->>'nextAfter')::uuid);
 r:=public.tw_d1_my_page((q->>'nextAfter')::uuid);
 rows:=(p->'items')||(q->'items')||(r->'items');
 if jsonb_array_length(p->'items')<>100 or jsonb_array_length(q->'items')<>100
  or jsonb_array_length(r->'items')<>2 or r->'nextAfter' is distinct from 'null'::jsonb
  or jsonb_array_length(public.tw_d1_my_list()->'items')<>100 then raise exception 'Incorrect page sizes';end if;
 for i in 0..201 loop
  if rows->i->>'submissionId' is distinct from '60000000-0000-4000-8000-'||lpad(((i+1)%202)::text,12,'0')
   or (rows->i) ?| array['values','applicantId','creationKey'] then raise exception 'Incorrect summary at %',i;end if;
 end loop;
 activity:=public.tw_d1_my_activity(org,grp);
 if jsonb_array_length(activity->'items')<>2 or not (activity->'items' @> (r->'items'))
  or public.tw_d1_my_activity(gen_random_uuid(),grp) is distinct from '{"items":[]}'::jsonb
  or public.tw_d1_my_activity(org,gen_random_uuid()) is distinct from '{"items":[]}'::jsonb
 then raise exception 'Group activity did not find just the draft and newest receipt';end if;
 q:=public.tw_d1_my_page('60000000-0000-4000-8000-000000000102');
 if jsonb_array_length(q->'items')<>100 or q->'nextAfter' is distinct from 'null'::jsonb then raise exception 'False continuation';end if;
end $$;
reset role;
update tw_identity.data_submissions set status='discarded',metadata_values='{}' where status='draft';
set local role authenticated;
do $$begin
 begin perform public.tw_d1_my_page('60000000-0000-4000-8000-000000000000');
  raise exception 'Discarded boundary accepted';exception when serialization_failure then null;end;
end $$;
reset role;
update tw_identity.data_intake_gate set enabled=false;
set local role authenticated;
do $$begin
 begin perform public.tw_d1_my_page(null);raise exception 'Disabled page allowed';exception when insufficient_privilege then null;end;
 begin perform public.tw_d1_my_activity(null,null);raise exception 'Disabled activity allowed';exception when insufficient_privilege then null;end;
end $$;
rollback;
