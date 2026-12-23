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
-- One draft, one earlier row and 200 identical submission times.
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id)
select ('60000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
 '20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),
 case when i=0 then 'draft' else 'submitted' end,
 case when i=1 then now()-interval '1 microsecond' when i>1 then now() end,
 case when i>0 then gen_random_uuid() end from generate_series(0,201) i;
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; p jsonb; q jsonb; r jsonb; i int;
begin
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
 begin perform public.tw_d1_received_page(org,null);raise exception 'Non-member read staff page';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 p:=public.tw_d1_received_page(org,null);
 q:=public.tw_d1_received_page(org,(p->>'nextAfter')::uuid);
 r:=public.tw_d1_received_page(org,(q->>'nextAfter')::uuid);
 if jsonb_array_length(p->'items')<>100 or jsonb_array_length(q->'items')<>100
  or jsonb_array_length(r->'items')<>1 or r->'nextAfter' is distinct from 'null'::jsonb
  or p->'items' is distinct from public.tw_d1_received(org)->'items'
 then raise exception 'Unexpected page shape';end if;
 for i in 0..200 loop
  if ((p->'items')||(q->'items')||(r->'items'))->i->>'submissionId' is distinct from
    '60000000-0000-4000-8000-'||lpad((case when i=200 then 1 else i+2 end)::text,12,'0')
  then raise exception 'Page order mismatch at %',i;end if;
 end loop;
 -- Exactly 100 remaining must not advertise an empty next page.
 q:=public.tw_d1_received_page(org,'60000000-0000-4000-8000-000000000102');
 if jsonb_array_length(q->'items')<>100 or q->'nextAfter' is distinct from 'null'::jsonb then raise exception 'False continuation';end if;
end $$;
reset role;
delete from tw_identity.group_grants where principal_id='00000000-0000-4000-8000-000000000003';
set local role authenticated;
do $$declare org uuid:='20000000-0000-4000-8000-000000000001';begin
 if public.tw_d1_received_page(org,null) is distinct from '{"items":[],"nextAfter":null}'::jsonb then raise exception 'Revoked group exposed';end if;
 begin perform public.tw_d1_received_page(org,'60000000-0000-4000-8000-000000000101');
 raise exception 'Revoked boundary accepted';exception when serialization_failure then null;end;
end $$;
rollback;
