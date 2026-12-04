-- Disposable synthetic records; tests full-set readiness independent of pages.
begin;
do $$begin
 if exists(select 1 from pg_catalog.pg_roles where rolname in ('anon','authenticated','tw_attachment_service','tw_attachment_cleanup') and has_function_privilege(rolname,'tw_identity.my_attachment_readiness(uuid)','EXECUTE')) then raise exception 'Private readiness exposed';end if;
end $$;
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
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'talaworks_managed','60000000-0000-4000-8000-000000000001','[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Fixture document","minFiles":101,"maxFiles":null,"maxBytes":1024,"allowedMimeTypes":["application/pdf"]}]','00000000-0000-4000-8000-000000000001');
-- Publish both immutable policies before any case uses this version.
insert into tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,policy,destination_id,slots)
values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'required_files','60000000-0000-4000-8000-000000000001','[{"slotId":"70000000-0000-4000-8000-000000000002","label":"Decision document","minFiles":1,"maxFiles":2,"maxBytes":1024,"allowedMimeTypes":["application/pdf"]}]');


insert into tw_identity.group_attachment_plans(org_id,group_id,mode,destination_id,slots)
select org_id,group_id,mode,destination_id,slots from tw_identity.attachment_rule_versions;
update tw_identity.groups set status='active' where id='30000000-0000-4000-8000-000000000001';
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key)
values('80000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',1,gen_random_uuid());
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
do $$declare p jsonb;begin
 p:=tw_identity.my_attachment_readiness('80000000-0000-4000-8000-000000000001');
 if p->>'canUpload' is distinct from 'true' or p->>'attachmentRequirementsMet' is distinct from 'false' or p->>'activeCount' is distinct from '0' then raise exception 'Empty required slot readiness failure';end if;
 update tw_identity.data_intake_gate set managed_cleanup_worker_enabled=false where singleton;
 p:=tw_identity.my_attachment_readiness('80000000-0000-4000-8000-000000000001');
 if p->>'canUpload' is distinct from 'false' then raise exception 'Readiness admitted upload without managed cleanup';end if;
 update tw_identity.data_intake_gate set managed_cleanup_worker_enabled=true,file_lifecycle_enabled=false where singleton;
 p:=tw_identity.my_attachment_readiness('80000000-0000-4000-8000-000000000001');
 if p->>'canUpload' is distinct from 'false' then raise exception 'Readiness admitted upload without file lifecycle';end if;
 update tw_identity.data_intake_gate set file_lifecycle_enabled=true where singleton;
end $$;
insert into tw_identity.attachment_reservations(id,org_id,group_id,rule_version,destination_id,submission_id,applicant_id,slot_id,request_key,expected_bytes,expected_sha256,expected_mime,expires_at)
select ('90000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'60000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','70000000-0000-4000-8000-000000000001',gen_random_uuid(),10,repeat('a',64),'application/pdf',now()+interval '5 minutes' from generate_series(1,102) i;
insert into tw_identity.attachment_transfer_attempts(reservation_id,draft_revision,state,generation,stored_at,committed_at)
select id,1,'committed','fixture-generation',now(),now() from tw_identity.attachment_reservations where id<>'90000000-0000-4000-8000-000000000102';
insert into tw_identity.committed_attachments(reservation_id)
select reservation_id from tw_identity.attachment_transfer_attempts;
do $$
declare s uuid:='80000000-0000-4000-8000-000000000001'; p jsonb; last_id uuid:='90000000-0000-4000-8000-000000000102';
begin
 p:=tw_identity.my_attachment_readiness(s);
 if p->>'activeCount' is distinct from '102' or p->>'blockingCount' is distinct from '1' or p->'slotCounts'->0->>'committedCount' is distinct from '101' or p->>'attachmentRequirementsMet' is distinct from 'false' then raise exception 'Unresolved attachment outside first page was ignored';end if;
 begin perform tw_identity.my_attachment_page(s,1,null,100);raise exception 'Default-off page accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set draft_attachment_pages_enabled=true where singleton;
 p:=tw_identity.my_attachment_page(s,1,null,100);
 if jsonb_array_length(p->'items')<>100 or p->>'nextCursor' is distinct from '90000000-0000-4000-8000-000000000100' or p->'summary'->>'blockingCount' is distinct from '1' then raise exception 'First page ignored global blocker';end if;
 p:=tw_identity.my_attachment_page(s,1,(p->>'nextCursor')::uuid,100);
 if jsonb_array_length(p->'items')<>2 or p->>'nextCursor' is not null or p->'summary'->>'activeCount' is distinct from '102' then raise exception 'Tail page or count invalid';end if;
 begin perform tw_identity.my_attachment_page(s,2,null,100);raise exception 'Stale revision accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.my_attachment_page(s,1,null,101);raise exception 'Oversize page accepted';exception when invalid_parameter_value then null;end;
 insert into tw_identity.attachment_transfer_attempts(reservation_id,draft_revision,state,generation,stored_at,committed_at) values(last_id,1,'committed','fixture-generation',now(),now());
 insert into tw_identity.committed_attachments(reservation_id) values(last_id);
 p:=tw_identity.my_attachment_readiness(s);
 if p->>'activeCount' is distinct from '102' or p->>'blockingCount' is distinct from '0' or p->'slotCounts'->0->>'committedCount' is distinct from '102' or p->>'attachmentRequirementsMet' is distinct from 'true' then raise exception 'Full-set readiness false negative';end if;
 if p ? 'items' or p ? 'destinationId' or p ? 'generation' then raise exception 'Summary exposes private details';end if;
 update tw_identity.attachment_reservations set cleanup_key=gen_random_uuid(),cleanup_requested_at=now() where id=last_id;
 p:=tw_identity.my_attachment_readiness(s);
 if p->>'blockingCount' is distinct from '1' or p->>'attachmentRequirementsMet' is distinct from 'false' then raise exception 'Pending cleanup accepted';end if;
 update tw_identity.attachment_reservations set cleanup_key=null,cleanup_requested_at=null where id=last_id;
 update tw_identity.attachment_destinations set quota_bytes=1000 where id='60000000-0000-4000-8000-000000000001';
 p:=tw_identity.my_attachment_readiness(s);
 if p->>'allocationWithinQuota' is distinct from 'false' or p->>'attachmentRequirementsMet' is distinct from 'false' then raise exception 'Over-quota readiness accepted';end if;
 update tw_identity.attachment_destinations set quota_bytes=10485760 where id='60000000-0000-4000-8000-000000000001';
 delete from tw_identity.group_applicants where principal_id='00000000-0000-4000-8000-000000000002';
 p:=tw_identity.my_attachment_readiness(s);
 if p->>'canUpload' is distinct from 'false' or p->>'attachmentRequirementsMet' is distinct from 'false' then raise exception 'Revoked applicant readiness accepted';end if;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 begin perform tw_identity.my_attachment_readiness(s);raise exception 'Staff accessed applicant draft readiness';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000004","session_id":"10000000-0000-4000-8000-000000000004"}',true);
 begin perform tw_identity.my_attachment_readiness(s);raise exception 'Other applicant accessed draft readiness';exception when insufficient_privilege then null;end;
end $$;

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
do $$declare p jsonb;begin
 p:=public.tw_d2_my_attachment_page('80000000-0000-4000-8000-000000000001',1,null,100);
 if jsonb_array_length(p->'items')<>100 or p->'summary'->>'canUpload' is distinct from 'false' then raise exception 'Owned revoked status mismatch';end if;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 begin perform public.tw_d2_my_attachment_page('80000000-0000-4000-8000-000000000001',1,null,100);raise exception 'Staff read applicant page';exception when insufficient_privilege then null;end;
end $$;
reset role;
do $$begin
 if has_function_privilege('anon','public.tw_d2_my_attachment_page(uuid,integer,uuid,integer)','EXECUTE') or has_function_privilege('tw_attachment_service','tw_identity.my_attachment_page(uuid,integer,uuid,integer)','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.my_attachment_page(uuid,integer,uuid,integer)','EXECUTE') then raise exception 'Unexpected page grant';end if;
end $$;
rollback;
