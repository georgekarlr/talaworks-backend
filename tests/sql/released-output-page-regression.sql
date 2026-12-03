-- Disposable synthetic released metadata, not provider or production evidence.
begin;
do $$begin
 if exists(select 1 from pg_catalog.pg_roles where rolname in ('anon','authenticated','tw_attachment_service','tw_attachment_cleanup') and (has_function_privilege(rolname,'tw_identity.released_output_page(uuid,uuid,integer)','EXECUTE') or has_function_privilege(rolname,'tw_identity.staff_output_readiness(uuid)','EXECUTE') or has_function_privilege(rolname,'tw_identity.staff_output_page(uuid,integer,integer,uuid,integer)','EXECUTE'))) then raise exception 'Private output page exposed';end if;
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

insert into tw_identity.intake_rule_versions(org_id,group_id,version,instructions,metadata_fields,repeat_policy,published_by) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'Fixture','[]','concurrent','00000000-0000-4000-8000-000000000001');
insert into tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,policy,destination_id,slots) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'required_files','60000000-0000-4000-8000-000000000001','[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Decision document","minFiles":1,"maxFiles":null,"maxBytes":1024,"allowedMimeTypes":["application/pdf"]}]');
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id) values ('80000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',1,'90000000-0000-4000-8000-000000000001','submitted',now(),gen_random_uuid());


update tw_identity.data_intake_gate set enabled=true,processing_enabled=true,approval_output_downloads_enabled=true,attachment_downloads_enabled=true,approval_output_enabled=true where singleton;
insert into tw_identity.organizations(id,name,owner_id) values ('20000000-0000-4000-8000-000000000002','Other tenant','00000000-0000-4000-8000-000000000004');
insert into tw_identity.memberships(org_id,principal_id) values ('20000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000004');
insert into tw_identity.approval_output_drafts(id,submission_id,author_id,case_revision)
values('a0000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',1);
insert into tw_identity.approval_output_reservations(id,draft_id,destination_id,slot_id,request_key,expected_bytes,expected_mime,expected_sha256,expires_at,attempt_id,claim_revision,generation,committed_at,attachment_id)
select ('c0000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'a0000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000001',gen_random_uuid(),10,'application/pdf',repeat('a',64),now()+interval '5 minutes',gen_random_uuid(),1,'fixture-generation',now(),('b0000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,102) i;
insert into tw_identity.data_case_workflow(submission_id,state) values ('80000000-0000-4000-8000-000000000001','in_review');
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
do $$begin
 if jsonb_array_length(tw_identity.released_output_page('80000000-0000-4000-8000-000000000001',null,100)->'items')<>0 then raise exception 'Unreleased rows exposed';end if;
end $$;
-- Staff readiness uses every active reservation; applicant cannot see draft summary.
do $$
declare s uuid:='80000000-0000-4000-8000-000000000001';p jsonb; tail_id uuid:='b0000000-0000-4000-8000-000000000102';
begin
 begin perform tw_identity.staff_output_page(s,1,1,null,100);raise exception 'Applicant accessed staff page';exception when insufficient_privilege then null;end;
 begin perform tw_identity.staff_output_readiness(s);raise exception 'Applicant accessed staff readiness';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
 p:=tw_identity.staff_output_readiness(s);
 if p->>'activeCount' is distinct from '102' or p->>'blockingCount' is distinct from '0' or p->>'outputRequirementsMet' is distinct from 'true' or p->>'canReviewRelease' is distinct from 'false' then raise exception 'Full-set staff readiness or missing runtime binding failure';end if;
 update tw_identity.approval_output_reservations set cleanup_key=gen_random_uuid(),cleanup_requested_at=now() where attachment_id=tail_id;
 p:=tw_identity.staff_output_readiness(s);
 if p->>'blockingCount' is distinct from '1' or p->'slotCounts'->0->>'committedCount' is distinct from '101' or p->>'outputRequirementsMet' is distinct from 'false' then raise exception 'Unresolved output beyond first page ignored';end if;
 p:=tw_identity.staff_output_page(s,1,1,null,100);
 if jsonb_array_length(p->'items')<>100 or p->>'nextCursor' is distinct from 'c0000000-0000-4000-8000-000000000100' or p->'summary'->>'blockingCount' is distinct from '1' or (p->'allowedCommands') ? 'approve_release' then raise exception 'Staff page ignored whole-set blocker';end if;
 p:=tw_identity.staff_output_page(s,1,1,(p->>'nextCursor')::uuid,100);
 if jsonb_array_length(p->'items')<>2 or p->>'nextCursor' is not null or p->'items'->1->>'status' is distinct from 'removal_pending' then raise exception 'Staff tail page mismatch';end if;
 begin perform tw_identity.staff_output_page(s,2,1,null,100);raise exception 'Stale case revision accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.staff_output_page(s,1,2,null,100);raise exception 'Stale output revision accepted';exception when serialization_failure then null;end;
 update tw_identity.approval_output_reservations set cleanup_key=null,cleanup_requested_at=null where attachment_id=tail_id;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
end $$;
insert into tw_identity.approval_output_releases(draft_id,submission_id,case_revision,draft_revision,released_by)
values('a0000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000001',1,1,'00000000-0000-4000-8000-000000000001');
update tw_identity.data_case_workflow set state='approved',decision='approved' where submission_id='80000000-0000-4000-8000-000000000001';
update tw_identity.data_submissions set revision=2 where id='80000000-0000-4000-8000-000000000001';
do $$
declare s uuid:='80000000-0000-4000-8000-000000000001';p jsonb;q jsonb;c uuid;n integer;
begin
 p:=tw_identity.released_output_page(s,null,100);
 if jsonb_array_length(p->'items')<>100 or p->>'nextCursor' is distinct from 'b0000000-0000-4000-8000-000000000100' then raise exception 'First output page failed';end if;
 c:=(p->>'nextCursor')::uuid;
 q:=tw_identity.released_output_page(s,c,100);
 if jsonb_array_length(q->'items')<>2 or q->>'nextCursor' is not null then raise exception 'Last output page failed';end if;
 if (select count(distinct x->>'attachmentId') from jsonb_array_elements((p->'items')||(q->'items')) x)<>102 then raise exception 'Output pagination duplicates or omission';end if;
 if exists(select 1 from jsonb_array_elements((p->'items')||(q->'items')) x where (select array_agg(k order by k) from jsonb_object_keys(x) k) is distinct from array['attachmentId','available','bytes','label','mime','slotId'] or x->>'available' is distinct from 'true') then raise exception 'Output projection failure';end if;
 if (select jsonb_agg(x order by x->>'attachmentId') from jsonb_array_elements(tw_identity.released_output_list(s)->'items') x) is distinct from (p->'items')||(q->'items') then raise exception 'Old/new output visibility mismatch';end if;
 if jsonb_array_length(tw_identity.released_output_page(s,'b0000000-0000-4000-8000-000000000102',100)->'items')<>0 then raise exception 'End cursor not empty';end if;
 foreach n in array array[0,101,null::integer] loop
  begin perform tw_identity.released_output_page(s,null,n);raise exception 'Invalid page limit accepted';exception when invalid_parameter_value then null;end;
 end loop;
 update tw_identity.attachment_destinations set enabled=false where id='60000000-0000-4000-8000-000000000001';
 p:=tw_identity.released_output_page(s,null,100);
 if jsonb_array_length(p->'items')<>100 or exists(select 1 from jsonb_array_elements(p->'items') x where x->>'available' is distinct from 'false') then raise exception 'Disabled output availability mismatch';end if;
 update tw_identity.attachment_destinations set enabled=true where id='60000000-0000-4000-8000-000000000001';
 update tw_identity.data_case_workflow set state='closed',closed_at=now() where submission_id=s;
 if jsonb_array_length(tw_identity.released_output_page(s,c,100)->'items')<>2 then raise exception 'Closed approved output lost';end if;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 p:=tw_identity.staff_output_readiness(s);
 if p->>'released' is distinct from 'true' or p->>'canReviewRelease' is distinct from 'false' then raise exception 'Released staff readiness permitted review';end if;
 if jsonb_array_length(tw_identity.released_output_page(s,null,100)->'items')<>100 then raise exception 'Scoped staff denied';end if;
 delete from tw_identity.group_grants where principal_id='00000000-0000-4000-8000-000000000003';
 begin perform tw_identity.staff_output_page(s,2,1,null,100);raise exception 'Revoked staff page accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.released_output_page(s,c,100);raise exception 'Revoked staff accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000004","session_id":"10000000-0000-4000-8000-000000000004"}',true);
 begin perform tw_identity.released_output_page(s,c,100);raise exception 'Other tenant accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
 update tw_identity.data_intake_gate set approval_output_downloads_enabled=false where singleton;
 begin perform tw_identity.released_output_page(s,c,100);raise exception 'Disabled output downloads accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
