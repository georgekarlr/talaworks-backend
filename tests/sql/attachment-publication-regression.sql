\set ON_ERROR_STOP on
-- Run only in disposable database after C2, C3 directory/settings and D1 candidates.
begin;
-- Check production-role boundary only when the disposable fixture defines service_role.
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where ((n.nspname='public' and p.proname='tw_d2_publish_attachment_rules') or (n.nspname='tw_identity' and p.proname in ('attachment_plan_detail','publish_attachment_rules','reserve_attachment','data_intake_control','data_rule_for_applicant')))
   and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('attachment_rule_versions','attachment_reservations') and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D2 publication service role boundary failed';end if;
 end if;
end $$;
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
insert into tw_identity.memberships(org_id,principal_id) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003','Manager');
insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes,enabled,verified_at) values
 ('60000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','talaworks_managed','Primary',10485760,true,now());
update tw_identity.attachment_destinations set quota_bytes=1024;
update tw_identity.data_intake_gate set enabled=true,processing_enabled=true,attachment_planning_enabled=true where singleton;
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001'; r jsonb;
 owner_claim text:='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
 manager_claim text:='{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}';
 plan jsonb:='{"confirm":true,"mode":"talaworks_managed","destinationId":"60000000-0000-4000-8000-000000000001","slots":[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Supporting document","minFiles":1,"maxFiles":5,"maxBytes":null,"allowedMimeTypes":["application/pdf","image/webp","application/vnd.openxmlformats-officedocument.wordprocessingml.document","text/plain"]},{"slotId":"70000000-0000-4000-8000-000000000002","label":"Extra documents","minFiles":0,"maxFiles":null,"maxBytes":null,"allowedMimeTypes":["application/pdf"]}]}';
begin
 perform set_config('request.jwt.claims',owner_claim,true);
 perform public.tw_d1_publish_rules(org,grp,1,'no_repeat');
 r:=public.tw_d2_save_attachment_plan(org,grp,2,plan);
 if not (r->>'canPublish')::boolean then raise exception 'Publication unavailable';end if;
 perform set_config('request.jwt.claims',manager_claim,true);
 begin perform public.tw_d2_publish_attachment_rules(org,grp,3,true);raise exception 'Manager published';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',owner_claim,true);
 begin perform public.tw_d2_publish_attachment_rules(org,grp,3,false);raise exception 'Missing confirmation';exception when invalid_parameter_value then null;end;
 r:=public.tw_d2_publish_attachment_rules(org,grp,3,true);
 if (r->>'publishedAttachmentVersion')::int<>1 or not (r->>'publicationMatchesPlan')::boolean or (r->>'uploadsAvailable')::boolean then raise exception 'Invalid publication';end if;
 begin perform public.tw_d2_publish_attachment_rules(org,grp,4,true);raise exception 'Republished immutable version';exception when insufficient_privilege then null;end;
 begin perform public.tw_d1_set_intake(org,grp,4,'open',true);raise exception 'File intake opened';exception when insufficient_privilege then null;end;
 perform public.tw_d2_save_attachment_plan(org,grp,4,'{"confirm":true,"mode":"none","destinationId":null,"slots":[]}');
 begin perform public.tw_d1_set_intake(org,grp,5,'open',true);raise exception 'Cleared plan bypassed published file rule';exception when insufficient_privilege then null;end;
 perform public.tw_d2_save_attachment_plan(org,grp,5,plan);
 if has_function_privilege('authenticated','tw_identity.reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)','EXECUTE') then raise exception 'Reservation exposed';end if;
end $$;
reset role;
-- Fixture-only activation and draft. D1 data-only routes remain blocked even here.
update tw_identity.groups set status='active' where id='30000000-0000-4000-8000-000000000001';
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key) values
 ('80000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',1,'80000000-0000-4000-8000-000000000002');
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
do $$
declare id uuid:='80000000-0000-4000-8000-000000000001'; slot uuid:='70000000-0000-4000-8000-000000000001'; key uuid:='90000000-0000-4000-8000-000000000001'; hash text:=repeat('a',64);
begin
 begin perform public.tw_d1_data_form('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001');raise exception 'D1 form bypass';exception when insufficient_privilege then null;end;
 begin perform tw_identity.reserve_attachment(id,1,slot,key,700,'application/pdf',hash);raise exception 'Reservation gate bypass';exception when insufficient_privilege then null;end;
end $$;
update tw_identity.data_intake_gate set attachment_reservations_enabled=true where singleton;
do $$
declare id uuid:='80000000-0000-4000-8000-000000000001'; slot uuid:='70000000-0000-4000-8000-000000000001'; key uuid:='90000000-0000-4000-8000-000000000001'; hash text:=repeat('a',64); r tw_identity.attachment_reservations%rowtype; replay tw_identity.attachment_reservations%rowtype;
begin
 r:=tw_identity.reserve_attachment(id,1,slot,key,400,'application/pdf',hash);
 replay:=tw_identity.reserve_attachment(id,1,slot,key,400,'application/pdf',hash);
 if r.id<>replay.id then raise exception 'Replay duplicated reservation';end if;
 begin perform tw_identity.reserve_attachment(id,1,slot,key,401,'application/pdf',hash);raise exception 'Changed replay accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000002',625,'text/plain',hash);raise exception 'Quota exceeded';exception when serialization_failure then null;end;
 perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000002',100,'text/plain',hash);
 perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000003',100,'application/pdf',hash);
 perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000004',100,'application/pdf',hash);
 perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000005',300,'application/pdf',hash);
 begin perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000006',1,'application/pdf',hash);raise exception 'Slot count exceeded';exception when serialization_failure then null;end;
 if (select sum(expected_bytes) from tw_identity.attachment_reservations)<>1000 then raise exception 'Reservation accounting mismatch';end if;
end $$;
-- The unlimited slot has no configured count cap; actual shared quota still applies.
do $$
declare id uuid:='80000000-0000-4000-8000-000000000001'; slot uuid:='70000000-0000-4000-8000-000000000002'; i integer;
begin
 for i in 1..6 loop
  perform tw_identity.reserve_attachment(id,1,slot,gen_random_uuid(),4,'application/pdf',repeat('a',64));
 end loop;
 if (select count(*) from tw_identity.attachment_reservations where slot_id=slot)<>6 then raise exception 'Unlimited slot count failed';end if;
 begin perform tw_identity.reserve_attachment(id,1,slot,gen_random_uuid(),1,'application/pdf',repeat('a',64));raise exception 'Unlimited slot bypassed quota';exception when serialization_failure then null;end;
 if (select sum(expected_bytes) from tw_identity.attachment_reservations)<>1024 then raise exception 'Unlimited slot accounting mismatch';end if;
end $$;
rollback;
