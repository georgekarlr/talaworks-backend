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
-- A member with no grant to this group cannot use the staff detail route.
insert into tw_identity.memberships(org_id,principal_id) values
 ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003');
update tw_identity.data_intake_gate set enabled=true,processing_enabled=true where singleton;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
select public.tw_d1_publish_rules('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'after_closure');
reset role;
-- Seed history from earlier forms. Only the four oldest receipts remain open.
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,
 status,submitted_at,receipt_id,metadata_values)
select ('60000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
 '20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),
 'submitted',now()-i*interval '1 minute',gen_random_uuid(),'{"private":"answer"}'
 from generate_series(1,105) i;
insert into tw_identity.data_case_workflow(submission_id,state,decision,closed_at)
 select id,'closed','approved',now() from tw_identity.data_submissions
 where submitted_at>now()-interval '102 minutes';
insert into tw_identity.data_case_workflow(submission_id,state,decision) values
 ('60000000-0000-4000-8000-000000000102','approved','approved'),
 ('60000000-0000-4000-8000-000000000103','rejected','rejected'),
 ('60000000-0000-4000-8000-000000000104','in_review',null);
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001';
 owner_claim text:=current_setting('request.jwt.claims');
 applicant_claim text:='{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}';
 empty_result jsonb:='{"items":[],"openCount":0,"openApplication":null}';
 prior text; new_id uuid; submitted jsonb; statuses text[]:=array['approved','rejected','in_review','received']; s jsonb; k uuid:=gen_random_uuid();
begin
 perform public.tw_d1_set_intake(org,grp,2,'open',true);
 if public.tw_d1_my_repeat_status(org,grp) is distinct from empty_result then raise exception 'Owner learned applicant activity';end if;
 perform set_config('request.jwt.claims',applicant_claim,true);
 if public.tw_d1_my_repeat_status(org,gen_random_uuid()) is distinct from empty_result
  or public.tw_d1_my_repeat_status(gen_random_uuid(),grp) is distinct from empty_result then raise exception 'Wrong group matched';end if;
 for i in 1..4 loop
  s:=public.tw_d1_my_repeat_status(org,grp);
  if s->'items'->0->>'submissionId' is distinct from '60000000-0000-4000-8000-000000000001'
   or (s->>'openCount')::int is distinct from 5-i
   or s->'openApplication'->>'state' is distinct from statuses[i]
   or s::text like '%private%' then raise exception 'Incorrect open summary %',i;end if;
  begin perform public.tw_d1_create_draft(org,grp,1,k);
    raise exception 'Repeat before all cases closed';exception when serialization_failure then null;end;
  perform set_config('request.jwt.claims',owner_claim,true);
  declare sid uuid:=(s->'openApplication'->>'submissionId')::uuid; rev int:=1;
  begin
   if i=4 then perform public.tw_d1_staff_command(org,grp,sid,rev,'start_review','');rev:=rev+1;end if;
   if i>=3 then perform public.tw_d1_staff_command(org,grp,sid,rev,'approve','Reviewed');rev:=rev+1;end if;
   perform public.tw_d1_staff_command(org,grp,sid,rev,'close','Done');
  end;
  perform set_config('request.jwt.claims',applicant_claim,true);
 end loop;
 s:=public.tw_d1_my_repeat_status(org,grp);
 if (s->>'openCount')::int is distinct from 0 or s->'openApplication' is distinct from 'null'::jsonb then raise exception 'All cases closed';end if;
 prior:=s->'items'->0->>'receiptId';
 new_id:=(public.tw_d1_create_draft(org,grp,1,k)->>'submissionId')::uuid;
 s:=public.tw_d1_my_repeat_status(org,grp);
 if jsonb_array_length(s->'items')<>2 or (s->>'openCount')::int<>0 then raise exception 'Draft counted as open';end if;
 perform public.tw_d1_draft_command(new_id,1,'save','{"40000000-0000-4000-8000-000000000001":0}');
 submitted:=public.tw_d1_draft_command(new_id,2,'submit',null);
 if submitted->>'receiptId' is null or submitted->>'receiptId'=prior
   or public.tw_d1_draft_command(new_id,2,'submit',null) is distinct from submitted
 then raise exception 'Repeat or retry receipt mismatch';end if;
 s:=public.tw_d1_my_repeat_status(org,grp);
 if s->'openApplication'->>'receiptId' is distinct from submitted->>'receiptId'
   or (s->>'openCount')::int is distinct from 1 then raise exception 'Repeat status mismatch';end if;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 if public.tw_d1_my_repeat_status(org,grp) is distinct from empty_result then raise exception 'Unrelated activity exposed';end if;
 begin perform public.tw_d1_staff_detail(org,grp,new_id);
  raise exception 'Unrelated member read repeat';exception when insufficient_privilege then null;end;
 begin perform public.tw_d1_staff_detail(org,grp,'60000000-0000-4000-8000-000000000001');
  raise exception 'Unrelated member read previous submission';exception when insufficient_privilege then null;end;
end $$;
reset role;
update tw_identity.data_intake_gate set processing_enabled=false;
set local role authenticated;
do $$begin
 begin perform public.tw_d1_my_repeat_status(null,null);
  raise exception 'Disabled processing allowed';exception when insufficient_privilege then null;end;
end $$;
rollback;
