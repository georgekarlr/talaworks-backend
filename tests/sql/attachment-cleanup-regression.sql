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
 plan jsonb:='{"confirm":true,"mode":"talaworks_managed","destinationId":"60000000-0000-4000-8000-000000000001","slots":[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Supporting document","minFiles":1,"maxFiles":2,"maxBytes":1024,"allowedMimeTypes":["application/pdf","image/webp","application/vnd.openxmlformats-officedocument.wordprocessingml.document","text/plain"]}]}';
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
 r:=tw_identity.reserve_attachment(id,1,slot,key,700,'application/pdf',hash);
 replay:=tw_identity.reserve_attachment(id,1,slot,key,700,'application/pdf',hash);
 if r.id<>replay.id then raise exception 'Replay duplicated reservation';end if;
 begin perform tw_identity.reserve_attachment(id,1,slot,key,701,'application/pdf',hash);raise exception 'Changed replay accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000002',400,'text/plain',hash);raise exception 'Quota exceeded';exception when serialization_failure then null;end;
 perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000002',324,'text/plain',hash);
 begin perform tw_identity.reserve_attachment(id,1,slot,'90000000-0000-4000-8000-000000000003',1,'application/pdf',hash);raise exception 'Slot count exceeded';exception when serialization_failure then null;end;
 if (select sum(expected_bytes) from tw_identity.attachment_reservations)<>1024 then raise exception 'Reservation accounting mismatch';end if;
end $$;

-- Continue the disposable fixture with two reservations occupying 1024 bytes.
do $$
declare r uuid;
begin
 select id into r from tw_identity.attachment_reservations where expected_bytes=700;
 if has_function_privilege('authenticated','tw_identity.claim_attachment_transfer(uuid,integer)','EXECUTE') or
 has_function_privilege('authenticated','tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)','EXECUTE') or
 has_function_privilege('anon','tw_identity.record_attachment_stored(uuid,uuid,uuid,text)','EXECUTE') then raise exception 'Transfer service boundary failed';end if;
 begin perform tw_identity.claim_attachment_transfer(r,1);raise exception 'Transfer gate bypass';exception when insufficient_privilege then null;end;
end $$;
update tw_identity.data_intake_gate set attachment_transfers_enabled=true where singleton;
do $$
declare r tw_identity.attachment_reservations%rowtype; second_res tw_identity.attachment_reservations%rowtype; claim jsonb; attempt uuid; receipt jsonb; second_claim jsonb;
begin
 select * into strict r from tw_identity.attachment_reservations where expected_bytes=700;
 select * into strict second_res from tw_identity.attachment_reservations where expected_bytes=324;
 claim:=tw_identity.claim_attachment_transfer(r.id,1);
 attempt:=(claim->>'attemptId')::uuid;
 if claim->>'objectId'<>r.object_id::text then raise exception 'Claim scope mismatch';end if;
 begin perform tw_identity.claim_attachment_transfer(r.id,1);raise exception 'Duplicate transfer claim';exception when serialization_failure then null;end;
 begin perform tw_identity.commit_verified_attachment(r.id,attempt,1,r.object_id,'fixture-generation',700,r.expected_sha256,r.expected_mime);raise exception 'Unstored object committed';exception when insufficient_privilege then null;end;
 perform tw_identity.record_attachment_stored(r.id,attempt,r.object_id,'fixture-generation');
 perform tw_identity.record_attachment_stored(r.id,attempt,r.object_id,'fixture-generation');
 begin perform tw_identity.record_attachment_stored(r.id,attempt,r.object_id,'different-generation');raise exception 'Generation overwritten';exception when serialization_failure then null;end;
 begin perform tw_identity.commit_verified_attachment(r.id,attempt,1,r.object_id,'different-generation',700,r.expected_sha256,r.expected_mime);raise exception 'Wrong generation committed';exception when insufficient_privilege then null;end;
 begin perform tw_identity.commit_verified_attachment(r.id,attempt,1,r.object_id,'fixture-generation',699,r.expected_sha256,r.expected_mime);raise exception 'Wrong byte count committed';exception when insufficient_privilege then null;end;
 receipt:=tw_identity.commit_verified_attachment(r.id,attempt,1,r.object_id,'fixture-generation',700,r.expected_sha256,r.expected_mime);
 if (receipt->>'revision')::int<>2 or receipt->>'attachmentId' is null or (receipt->>'bytes')::int<>700 then raise exception 'Commit projection failed';end if;
 if (select count(*) from tw_identity.committed_attachments)<>1 or (select sum(expected_bytes) from tw_identity.attachment_reservations)<>1024 then raise exception 'Accounting mismatch';end if;
 begin perform tw_identity.commit_verified_attachment(r.id,attempt,1,r.object_id,'fixture-generation',700,r.expected_sha256,r.expected_mime);raise exception 'Duplicate commit accepted';exception when serialization_failure then null;end;
 second_claim:=tw_identity.claim_attachment_transfer(second_res.id,2);
 perform tw_identity.record_attachment_stored(second_res.id,(second_claim->>'attemptId')::uuid,second_res.object_id,'fixture-second');
 -- Simulate revocation under the fixture transaction, not a real account change.
 delete from tw_identity.group_applicants where group_id=second_res.group_id and principal_id=second_res.applicant_id;
 begin perform tw_identity.commit_verified_attachment(second_res.id,(second_claim->>'attemptId')::uuid,2,second_res.object_id,'fixture-second',324,second_res.expected_sha256,second_res.expected_mime);raise exception 'Revoked applicant committed';exception when insufficient_privilege then null;end;
 if (select state from tw_identity.attachment_transfer_attempts where reservation_id=second_res.id)<>'stored' or (select count(*) from tw_identity.committed_attachments)<>1 then raise exception 'Failed commit lost stored marker';end if;
end $$;

-- Earlier transfer fixture revoked eligibility after one committed and one stored attachment.
do $$declare r uuid:='80000000-0000-4000-8000-000000000001'; s jsonb;begin
 s:=tw_identity.my_attachment_status(r);
 if jsonb_array_length(s->'items')<>2 or (s->>'canUpload')::boolean then raise exception 'Owned status mismatch';end if;
 if (select count(*) from jsonb_array_elements(s->'items') x where x->>'status'='committed')<>1 or (select count(*) from jsonb_array_elements(s->'items') x where x->>'status'='unconfirmed')<>1 then raise exception 'Commit status mismatch';end if;
 if exists(select 1 from jsonb_array_elements(s->'items') x where x ? 'generation' or x ? 'objectId' or x ? 'sha256') then raise exception 'Private object data leaked';end if;
 begin perform public.tw_d1_draft_command(r,2,'discard',null);raise exception 'Discard bypassed charged storage';exception when serialization_failure then null;end;
 if has_function_privilege('authenticated','tw_identity.service_claim_attachment(uuid,uuid,integer)','EXECUTE') or has_function_privilege('authenticated','tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)','EXECUTE') or has_table_privilege('tw_attachment_service','tw_identity.attachment_reservations','SELECT,INSERT,UPDATE,DELETE') then raise exception 'Service privilege boundary failed';end if;
 if not has_function_privilege('tw_attachment_service','tw_identity.service_claim_attachment(uuid,uuid,integer)','EXECUTE') then raise exception 'Service cannot claim';end if;
end $$;
insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001');
do $$begin
 begin perform tw_identity.require_committed_file_slots('80000000-0000-4000-8000-000000000001');raise exception 'Unconfirmed reservation passed readiness';exception when serialization_failure then null;end;
end $$;
set local role authenticated;
do $$begin
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 begin perform public.tw_d2_my_attachment_status('80000000-0000-4000-8000-000000000001');raise exception 'Other applicant status leakage';exception when insufficient_privilege then null;end;
end $$;
reset role;

-- Fixture has one committed and one stored object. Applicant 2 was re-added.
update tw_identity.data_intake_gate set attachment_cleanup_enabled=true where singleton;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
do $$
declare draft uuid:='80000000-0000-4000-8000-000000000001'; r tw_identity.attachment_reservations%rowtype; other_res tw_identity.attachment_reservations%rowtype; s jsonb; target jsonb; rev int;
begin
 select * into strict r from tw_identity.attachment_reservations where expected_bytes=700;
 select * into strict other_res from tw_identity.attachment_reservations where expected_bytes=324;
 select revision into rev from tw_identity.data_submissions where id=draft;
 begin perform tw_identity.request_attachment_removal(draft,r.id,rev,false);raise exception 'Missing confirmation accepted';exception when invalid_parameter_value then null;end;
 s:=tw_identity.request_attachment_removal(draft,r.id,rev,true);
 if not exists(select 1 from jsonb_array_elements(s->'items') x where x->>'reservationId'=r.id::text and x->>'status'='removal_pending' and x->>'attachmentId' is null) then raise exception 'Pending state missing';end if;
 if (select sum(expected_bytes) from tw_identity.attachment_reservations where released_at is null)<>1024 then raise exception 'Premature release';end if;
 target:=tw_identity.attachment_cleanup_target(r.id);
 begin perform tw_identity.finish_attachment_cleanup(r.id,(target->>'cleanupKey')::uuid,r.object_id,'wrong');raise exception 'Wrong generation released';exception when insufficient_privilege then null;end;
 perform tw_identity.finish_attachment_cleanup(r.id,(target->>'cleanupKey')::uuid,r.object_id,target->>'generation');
 if (select sum(expected_bytes) from tw_identity.attachment_reservations where released_at is null)<>324 then raise exception 'Capacity not released';end if;
 if has_function_privilege('authenticated','tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)','EXECUTE') then raise exception 'Browser can claim deletion';end if;
 -- Old reservation ID cannot be claimed again; retained tombstone prevents replay.
 select revision into rev from tw_identity.data_submissions where id=draft;
 begin perform tw_identity.claim_attachment_transfer(r.id,rev);raise exception 'Released reservation claimed';exception when serialization_failure then null;end;
 -- Insert a never-claimed synthetic reservation by the real reservation function.
 r:=tw_identity.reserve_attachment(draft,rev,other_res.slot_id,'90000000-0000-4000-8000-000000000003',100,'application/pdf',repeat('a',64));
 s:=tw_identity.request_attachment_removal(draft,r.id,rev,true);
 if exists(select 1 from jsonb_array_elements(s->'items') x where x->>'reservationId'=r.id::text) or (select release_reason from tw_identity.attachment_reservations where id=r.id)<>'never_claimed' then raise exception 'Unclaimed cancel failed';end if;
 select revision into rev from tw_identity.data_submissions where id=draft;
 begin perform tw_identity.reserve_attachment(draft,rev,other_res.slot_id,'90000000-0000-4000-8000-000000000003',100,'application/pdf',repeat('a',64));raise exception 'Released key reused';exception when serialization_failure then null;end;
end $$;
rollback;
