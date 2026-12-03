-- Synthetic committed metadata only; no provider reads or live database writes.
-- Run after all D2 candidates in a newly initialized disposable database.
begin;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'data'||i||'@example.invalid',now() from generate_series(1,4) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,4) i;
insert into tw_identity.principals(id) select id from auth.users where email like 'data%@example.invalid';
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users where email like 'data%@example.invalid';
insert into tw_identity.organizations(id,name,owner_id) values ('20000000-0000-4000-8000-000000000001','Data fixture','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',true);
insert into tw_identity.groups(id,org_id,name,owner_id,status) values ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Data group','00000000-0000-4000-8000-000000000001','paused');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','Owner');
insert into tw_identity.group_intake_settings(org_id,group_id,instructions,metadata_fields,eligibility_mode) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','Fixture instructions','[{"id":"40000000-0000-4000-8000-000000000001","label":"Amount","type":"number","required":true}]','allowlist');
insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003','Manager');

insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes) values
 ('60000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','talaworks_managed','Managed fixture',10485760);
do $$begin
 begin update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000001';raise exception 'Unbound managed enabled';exception when insufficient_privilege then null;end;
end $$;
insert into tw_identity.managed_destination_bindings(destination_id,provider,fingerprint) values ('60000000-0000-4000-8000-000000000001','b2_native_v4',repeat('a',64));
update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000001';

update tw_identity.data_intake_gate set enabled=true,processing_enabled=true,attachment_planning_enabled=true,
 attachment_reservations_enabled=true,attachment_transfers_enabled=true,attachment_cleanup_enabled=true,
 file_lifecycle_enabled=true,managed_cleanup_worker_enabled=true where singleton;
insert into tw_identity.intake_rule_versions(org_id,group_id,version,instructions,metadata_fields,repeat_policy,published_by)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'Fixture','[]','concurrent','00000000-0000-4000-8000-000000000001');
insert into tw_identity.attachment_rule_versions(org_id,group_id,rule_version,mode,destination_id,slots,published_by)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'talaworks_managed','60000000-0000-4000-8000-000000000001','[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Fixture document","minFiles":1,"maxFiles":null,"maxBytes":1024,"allowedMimeTypes":["application/pdf"]}]','00000000-0000-4000-8000-000000000001');
-- Publish both immutable policies before any case uses this version.
insert into tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,policy,destination_id,slots)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'required_files','60000000-0000-4000-8000-000000000001','[{"slotId":"70000000-0000-4000-8000-000000000002","label":"Decision document","minFiles":1,"maxFiles":2,"maxBytes":1024,"allowedMimeTypes":["application/pdf"]}]');

update tw_identity.data_intake_gate set attachment_downloads_enabled=true,byos_enabled=true where singleton;
insert into tw_identity.organizations(id,name,owner_id) values ('20000000-0000-4000-8000-000000000002','Other tenant','00000000-0000-4000-8000-000000000004');
insert into tw_identity.memberships(org_id,principal_id) values ('20000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000004');
insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes) values
 ('60000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','byos','Customer fixture',10485760);
insert into tw_identity.byos_destination_bindings(destination_id,provider,fingerprint) values ('60000000-0000-4000-8000-000000000002','b2_native_v4',repeat('b',64));
update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000002';
insert into tw_identity.intake_rule_versions(org_id,group_id,version,instructions,metadata_fields,repeat_policy,published_by)
select org_id,group_id,2,instructions,metadata_fields,repeat_policy,published_by from tw_identity.intake_rule_versions where version=1;
insert into tw_identity.attachment_rule_versions(org_id,group_id,rule_version,mode,destination_id,slots,published_by)
select org_id,group_id,2,'byos','60000000-0000-4000-8000-000000000002',slots,published_by from tw_identity.attachment_rule_versions where rule_version=1;
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id)
select ('80000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',case when i=2 then 2 else 1 end,gen_random_uuid(),'submitted',now(),gen_random_uuid() from generate_series(1,3) i;
insert into tw_identity.attachment_reservations(id,org_id,group_id,rule_version,destination_id,submission_id,applicant_id,slot_id,request_key,expected_bytes,expected_sha256,expected_mime,expires_at)
select ('90000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,s.org_id,s.group_id,s.rule_version,v.destination_id,s.id,s.applicant_id,'70000000-0000-4000-8000-000000000001',gen_random_uuid(),10,repeat('a',64),'application/pdf',now()+interval '5 minutes'
from generate_series(1,103) i join tw_identity.data_submissions s on s.id=case when i=103 then '80000000-0000-4000-8000-000000000002'::uuid else '80000000-0000-4000-8000-000000000001'::uuid end join tw_identity.attachment_rule_versions v on v.group_id=s.group_id and v.rule_version=s.rule_version;
insert into tw_identity.attachment_transfer_attempts(reservation_id,draft_revision,state,generation,stored_at,committed_at)
select id,1,'committed','fixture-generation',now(),now() from tw_identity.attachment_reservations;
insert into tw_identity.committed_attachments(id,reservation_id)
select ('a0000000-0000-4000-8000-'||right(id::text,12))::uuid,id from tw_identity.attachment_reservations;
-- Only privileged fixture admin can execute the new private candidate.
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
do $$
declare s uuid:='80000000-0000-4000-8000-000000000001'; b uuid:='80000000-0000-4000-8000-000000000002'; e uuid:='80000000-0000-4000-8000-000000000003'; p jsonb; q jsonb; cursor_id uuid; n integer;
begin
 p:=tw_identity.submitted_attachment_page(s,null,100);
 if jsonb_array_length(p->'items')<>100 or p->>'nextCursor' is distinct from 'a0000000-0000-4000-8000-000000000100' then raise exception 'First page boundary failed';end if;
 cursor_id:=(p->>'nextCursor')::uuid;
 q:=tw_identity.submitted_attachment_page(s,cursor_id,100);
 if jsonb_array_length(q->'items')<>2 or q->>'nextCursor' is not null then raise exception 'Final page boundary failed';end if;
 if (select count(distinct x->>'attachmentId') from jsonb_array_elements((p->'items')||(q->'items')) x)<>102 then raise exception 'Duplicate or missing attachment';end if;
 if exists(select 1 from jsonb_array_elements((p->'items')||(q->'items')) x where (select array_agg(k order by k) from jsonb_object_keys(x) k) is distinct from array['attachmentId','bytes','label','mime','slotId']) then raise exception 'Unexpected private metadata';end if;
 if jsonb_array_length(tw_identity.submitted_attachment_page(s,null,1)->'items')<>1 or tw_identity.submitted_attachment_page(s,'a0000000-0000-4000-8000-000000000002',100)->>'nextCursor' is not null then raise exception 'Exact-boundary page failed';end if;
 if jsonb_array_length(tw_identity.submitted_attachment_page(e,null,100)->'items')<>0 or jsonb_array_length(tw_identity.submitted_attachment_page(s,'a0000000-0000-4000-8000-000000000103',100)->'items')<>0 then raise exception 'Empty or foreign cursor page failed';end if;
 if jsonb_array_length(tw_identity.submitted_attachment_page(b,null,100)->'items')<>1 then raise exception 'BYOS listing failed';end if;
 foreach n in array array[0,101,null::integer] loop
  begin perform tw_identity.submitted_attachment_page(s,null,n);raise exception 'Invalid page limit accepted';exception when invalid_parameter_value then null;end;
 end loop;
 update tw_identity.data_intake_gate set byos_enabled=false where singleton;
 if jsonb_array_length(tw_identity.submitted_attachment_page(b,null,100)->'items')<>0 then raise exception 'Disabled BYOS leaked';end if;
 update tw_identity.attachment_destinations set enabled=false where id='60000000-0000-4000-8000-000000000001';
 if jsonb_array_length(tw_identity.submitted_attachment_page(s,cursor_id,100)->'items')<>0 then raise exception 'Disabled managed destination leaked';end if;
 update tw_identity.attachment_destinations set enabled=true where id='60000000-0000-4000-8000-000000000001';
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 if jsonb_array_length(tw_identity.submitted_attachment_page(s,null,100)->'items')<>100 then raise exception 'Scoped staff denied';end if;
 delete from tw_identity.group_grants where principal_id='00000000-0000-4000-8000-000000000003';
 begin perform tw_identity.submitted_attachment_page(s,cursor_id,100);raise exception 'Revoked staff cursor accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000004","session_id":"10000000-0000-4000-8000-000000000004"}',true);
 begin perform tw_identity.submitted_attachment_page(s,cursor_id,100);raise exception 'Cross-tenant cursor accepted';exception when insufficient_privilege then null;end;
end $$;

-- Exercise the separately gated invoker wrapper under the actual authenticated role.
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
do $$begin
 begin perform public.tw_d2_submitted_attachment_page('80000000-0000-4000-8000-000000000001',null,100);raise exception 'Disabled RPC accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.submitted_attachment_page('80000000-0000-4000-8000-000000000001',null,100);raise exception 'Private function exposed';exception when insufficient_privilege then null;end;
end $$;
reset role;
update tw_identity.data_intake_gate set attachment_pages_enabled=true where singleton;
set local role authenticated;
do $$declare p jsonb;begin
 p:=public.tw_d2_submitted_attachment_page('80000000-0000-4000-8000-000000000001',null,100);
 if jsonb_array_length(p->'items')<>100 then raise exception 'Authenticated page denied';end if;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000004","session_id":"10000000-0000-4000-8000-000000000004"}',true);
 begin perform public.tw_d2_submitted_attachment_page('80000000-0000-4000-8000-000000000001',(p->>'nextCursor')::uuid,100);raise exception 'Cross-tenant RPC accepted';exception when insufficient_privilege then null;end;
end $$;
reset role;
do $$begin
 if has_function_privilege('anon','public.tw_d2_submitted_attachment_page(uuid,uuid,integer)','EXECUTE') or has_function_privilege('tw_attachment_service','tw_identity.submitted_attachment_page_authorized(uuid,uuid,integer)','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.submitted_attachment_page_authorized(uuid,uuid,integer)','EXECUTE') then raise exception 'Unexpected page RPC grant';end if;
end $$;
rollback;
