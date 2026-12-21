-- Assert exact business effects after ordered requests or competing sessions.
do $$
begin
 if (select count(*) from tw_identity.workflow_applications)<>1
  or (select count(*) from tw_identity.workflow_visits)<>1
  or not exists(select 1 from tw_identity.workflow_visits where version=2 and state='approved' and revision=8)
  or (select count(*) from tw_identity.workflow_step_instances)<>2
  or (select count(*) from tw_identity.workflow_submission_units where state='accepted')<>2
  or (select count(*) from tw_identity.workflow_transition_receipts)<>2
  or (select count(*) from tw_identity.workflow_chat_entries where kind='submission_accepted')<>2
  or (select count(*) from tw_identity.workflow_chat_entries where kind='step_changed')<>1
  or (select count(*) from tw_identity.workflow_chat_entries where official_status='approved')<>1
  or exists(select 1 from tw_identity.workflow_chat_entries where official_status='rejected')
  or (select count(*) from tw_identity.audit where event='workflow_transition_next_step')<>1
  or (select count(*) from tw_identity.audit where event='workflow_transition_approve')<>1
  or exists(select 1 from tw_identity.audit where event='workflow_transition_reject')
 then raise exception 'Duplicate or missing workflow effects';end if;
end $$;

-- Applicant-only final decisions. Roll back all read markers and access
-- changes so the same checks also work after the browser rehearsal.
begin;
do $$
declare n tw_identity.workflow_decision_notices%rowtype;g uuid;p jsonb;q jsonb;role_name text;
begin
 select * into strict n from tw_identity.workflow_decision_notices;
 select group_id into strict g from tw_identity.workflow_visits where id=n.visit_id;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_table_privilege(role_name,'tw_identity.workflow_decision_notices','SELECT,INSERT,UPDATE,DELETE')
   or has_table_privilege(role_name,'tw_identity.workflow_decision_reads','SELECT,INSERT,UPDATE,DELETE')
   or has_function_privilege(role_name,'tw_identity.workflow_my_decisions(uuid,uuid,integer)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_decision_detail(uuid,uuid,uuid,uuid,uuid,boolean)','EXECUTE')
  then raise exception 'Notice rights exposed';end if;
 end loop;
 perform admission_test.as_actor(4);
 if tw_identity.workflow_my_decisions(n.org_id,null,5)->'items' is distinct from '[]'::jsonb then raise exception 'Other applicant listed notice';end if;
 begin perform tw_identity.workflow_decision_detail(n.org_id,g,n.application_id,n.visit_id,n.id,true);
  raise exception 'Other applicant acknowledged';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(2);
 p:=tw_identity.workflow_my_decisions(n.org_id,null,5);
 if jsonb_array_length(p->'items')<>1 or p#>>'{items,0,outcome}' is distinct from 'approved'
  or (p#>'{items,0}') ?| array['directions','approvalReference','applicantId','actorId','answers']
  or tw_identity.workflow_my_decisions(n.org_id,n.id,5)->'items' is distinct from '[]'::jsonb
 then raise exception 'Unexpected notice summary';end if;
 begin perform tw_identity.workflow_decision_detail(n.org_id,g,n.application_id,n.visit_id,gen_random_uuid(),true);
  raise exception 'Wrong notice';exception when insufficient_privilege then null;end;
 p:=tw_identity.workflow_decision_detail(n.org_id,g,n.application_id,n.visit_id,n.id,false);
 if p->>'approvalReference' is distinct from upper(replace(n.approval_reference::text,'-','')) or n.approval_reference is null
  or p->>'read' is distinct from (exists(select 1 from tw_identity.workflow_decision_reads where notice_id=n.id))::text
 then raise exception 'Invalid approval record';end if;
 q:=tw_identity.workflow_decision_detail(n.org_id,g,n.application_id,n.visit_id,n.id,true);
 if q is distinct from p||'{"read":true}'::jsonb or q is distinct from tw_identity.workflow_decision_detail(n.org_id,g,n.application_id,n.visit_id,n.id,true)
  or (select count(*) from tw_identity.workflow_decision_reads)<>1
  or (select revision from tw_identity.workflow_visits where id=n.visit_id)<>8
 then raise exception 'Read acknowledgement changed outcome';end if;
 delete from tw_identity.group_applicants where group_id=g and principal_id=n.applicant_id;
 if tw_identity.workflow_my_decisions(n.org_id,null,5)->'items' is distinct from '[]'::jsonb then raise exception 'Revoked applicant listed notice';end if;
 begin perform tw_identity.workflow_decision_detail(n.org_id,g,n.application_id,n.visit_id,n.id,false);
  raise exception 'Revoked applicant read decision';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_decisions_enabled=false where singleton;
 begin perform tw_identity.workflow_my_decisions(n.org_id,null,5);raise exception 'Disabled notice page';exception when insufficient_privilege then null;end;
end $$;
rollback;

-- Isolated owner actions after approval. Keep the decision and its
-- acknowledgement available for other scenarios by rolling everything back.
begin;
do $$
declare v tw_identity.workflow_visits%rowtype;o uuid;g uuid;k uuid:=gen_random_uuid();review uuid;prior uuid;
 p jsonb;q jsonb;role_name text;
begin
 select * into strict v from tw_identity.workflow_visits;o:=v.org_id;g:=v.group_id;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_table_privilege(role_name,'tw_identity.workflow_erasure_scope','SELECT,INSERT,UPDATE,DELETE')
   or has_table_privilege(role_name,'tw_identity.workflow_erasure_receipts','SELECT,INSERT,UPDATE,DELETE')
   or has_function_privilege(role_name,'tw_identity.workflow_test_erase(uuid,uuid,uuid,uuid,boolean)','execute')
   or has_function_privilege(role_name,'tw_identity.workflow_erasure_page(uuid,uuid,bigint,integer)','execute')
   or has_table_privilege(role_name,'tw_identity.workflow_retention_events','SELECT,INSERT,UPDATE,DELETE')
   or has_table_privilege(role_name,'tw_identity.workflow_retention_checks','SELECT,INSERT,UPDATE,DELETE')
   or has_function_privilege(role_name,'tw_identity.workflow_retention_command(uuid,uuid,uuid,integer,integer,text,text,uuid,uuid,boolean)','execute')
   or has_function_privilege(role_name,'tw_identity.workflow_retention_page(uuid,uuid,text,uuid,integer)','execute')
  then raise exception 'Retention rights exposed';end if;
 end loop;
 perform admission_test.as_actor(2);
 update tw_identity.data_intake_gate set workflow_status_sharing_enabled=true where singleton;
 insert into tw_identity.workflow_status_policies values(o,g,v.version);
 declare notice uuid:=(select id from tw_identity.workflow_decision_notices);
 begin
  perform tw_identity.workflow_decision_detail(o,g,v.application_id,v.id,notice,true);
  p:=tw_identity.workflow_status_share(o,g,v.application_id,v.id,notice,'create',repeat('d',64),null,true);
  perform tw_identity.workflow_status_share(o,g,v.application_id,v.id,notice,'revoke',null,(p->>'linkId')::uuid,true);
 end;
 perform admission_test.as_actor(3);
 begin perform tw_identity.workflow_retention_page(o,g,'closed',null,5);
  raise exception 'Manager saw owner queue';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_retention_command(o,g,v.id,8,0,'archive','Review',null,k,true);
  raise exception 'Manager archived';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(1);
 begin perform tw_identity.workflow_request_owner_deletion(o,g,v.id,8,k,true);
  raise exception 'Legacy path bypass';exception when insufficient_privilege then null;end;
 begin perform tw_identity.workflow_retention_command(o,g,v.id,8,0,'archive','Review',null,k,false);
  raise exception 'Missing consent';exception when invalid_parameter_value then null;end;
 p:=tw_identity.workflow_retention_command(o,g,v.id,8,0,'archive','Review',null,k,true);
 if p is distinct from tw_identity.workflow_retention_command(o,g,v.id,8,0,'archive','Review',null,k,true)
  or (select count(*) from tw_identity.workflow_retention_events)<>1
 then raise exception 'Archive replay';end if;
 begin perform tw_identity.workflow_retention_command(o,g,v.id,8,0,'archive','Changed reason',null,k,true);
  raise exception 'Request key reused';exception when serialization_failure then null;end;
 p:=tw_identity.workflow_retention_page(o,g,'archived',null,5);
 if (p#>'{items,0,blockers}' ? 'review_required') is distinct from true then raise exception 'Missing check accepted';end if;
 perform admission_test.as_actor(2);
 if jsonb_array_length(tw_identity.workflow_my_decisions(o,null,5)->'items')<>1 then raise exception 'Archive hid approval';end if;
 perform admission_test.as_actor(1);
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,checked_at,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,1,8,now()-interval '2 days',now()-interval '1 day',now(),false,0,0,false) returning id into prior;
 begin perform tw_identity.workflow_retention_command(o,g,v.id,8,1,'request_deletion','Expired',prior,gen_random_uuid(),true);
  raise exception 'Expired check accepted';exception when insufficient_privilege then null;end;
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,1,8,now()+interval '1 hour',now()+interval '1 day',true,1,1,true) returning id into review;
 p:=tw_identity.workflow_retention_page(o,g,'archived',null,5);
 if not (p#>'{items,0,blockers}' ?& array['deadline','external_hold','live_links','shared_files','unsettled'])
 then raise exception 'Retention blockers missed';end if;
 begin perform tw_identity.workflow_retention_command(o,g,v.id,8,1,'request_deletion','Blocked',review,gen_random_uuid(),true);
  raise exception 'Unsafe freeze';exception when insufficient_privilege then null;end;
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,1,8,now()+interval '1 hour',now(),false,0,0,false) returning id into prior;
 if tw_identity.workflow_retention_page(o,g,'archived',null,5)#>'{items,0,blockers}' is distinct from '[]'::jsonb then raise exception 'Ready review missing';end if;
 perform tw_identity.workflow_retention_command(o,g,v.id,8,1,'hold','Pending appeal',null,gen_random_uuid(),true);
 begin perform tw_identity.workflow_retention_command(o,g,v.id,8,1,'request_deletion','Stale review',prior,gen_random_uuid(),true);
  raise exception 'Late hold ignored';exception when serialization_failure then null;end;
 perform tw_identity.workflow_retention_command(o,g,v.id,8,2,'restore','Reopen archive',null,gen_random_uuid(),true);
 if tw_identity.workflow_retention_page(o,g,'closed',null,5)#>>'{items,0,holdReason}' is distinct from 'Pending appeal'
 then raise exception 'Restore bypassed hold';end if;
 perform tw_identity.workflow_retention_command(o,g,v.id,8,3,'release_hold','Appeal closed',null,gen_random_uuid(),true);
 perform tw_identity.workflow_retention_command(o,g,v.id,8,4,'archive','Resolved',null,gen_random_uuid(),true);
 begin perform tw_identity.workflow_retention_command(o,g,v.id,8,5,'request_deletion','Superseded',prior,gen_random_uuid(),true);
  raise exception 'Old assessment reused';exception when insufficient_privilege then null;end;
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,5,8,now()+interval '1 hour',now(),false,0,0,false) returning id into review;
 k:=gen_random_uuid();
 q:=tw_identity.workflow_retention_command(o,g,v.id,8,5,'request_deletion','Review complete',review,k,true);
 if q is distinct from tw_identity.workflow_retention_command(o,g,v.id,8,5,'request_deletion','Review complete',review,k,true)
  or q->>'state' is distinct from 'deletion_pending' or (select count(*) from tw_identity.workflow_owner_deletions)<>1
  or (select count(*) from tw_identity.workflow_retention_events)<>6
  or (select count(*) from tw_identity.audit where event='workflow_owner_deletion_requested')<>1
  or (select count(*) from tw_identity.workflow_decision_notices)<>1
 then raise exception 'Freeze receipt mismatch';end if;
 if tw_identity.workflow_retention_history(o,g,v.id,6,null,3)->'fileReview' is distinct from 'null'::jsonb
 then raise exception 'Empty queue incorrectly verified';end if;
 update tw_identity.data_intake_gate set workflow_frozen_cleanup_enabled=true,workflow_attachment_ownership_enabled=true,
  workflow_attachment_reservations_enabled=true,workflow_verified_files_enabled=true where singleton;
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,6,9,clock_timestamp()+interval '1 hour',now(),false,0,0,false) returning id into review;
 p:=tw_identity.workflow_verify_frozen_inventory((select id from tw_identity.workflow_owner_deletions where visit_id=v.id),review);
 if p->>'files' is distinct from '0' or tw_identity.workflow_retention_history(o,g,v.id,6,null,3)->'fileReview' is distinct from p
 then raise exception 'Empty file review';end if;
 perform admission_test.as_actor(2);
 if jsonb_array_length(tw_identity.workflow_my_decisions(o,null,5)->'items')<>0 then raise exception 'Frozen approval visible';end if;
 perform admission_test.as_actor(1);
 declare deletion uuid:=(select id from tw_identity.workflow_owner_deletions);
  creation uuid:=(select creation_key from tw_identity.workflow_applications where id=v.application_id);last_check uuid;
 begin
  begin perform tw_identity.workflow_test_erase(o,g,deletion,review,true);raise exception 'Erasure gate open';exception when insufficient_privilege then null;end;
  update tw_identity.data_intake_gate set workflow_test_erasure_enabled=true where singleton;
  begin delete from tw_identity.workflow_chat_entries where visit_id=v.id;raise exception 'Direct delete allowed';exception when insufficient_privilege then null;end;
  begin perform tw_identity.workflow_test_erase(o,g,deletion,review,true);raise exception 'Inventory reused as clearance';exception when insufficient_privilege then null;end;
  insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
   values(v.id,6,9,clock_timestamp()+interval '1 hour',now(),false,0,0,false) returning id into last_check;
  perform admission_test.as_actor(3);
  begin perform tw_identity.workflow_test_erase(o,g,deletion,last_check,true);raise exception 'Manager erased';exception when insufficient_privilege then null;end;
  begin perform tw_identity.workflow_erasure_page(o,g,null,5);raise exception 'Manager read receipts';exception when insufficient_privilege then null;end;
  perform admission_test.as_actor(1);
  begin perform tw_identity.workflow_test_erase(o,g,deletion,last_check,false);raise exception 'Erased without confirmation';exception when insufficient_privilege then null;end;
  perform tw_identity.workflow_retention_command(o,g,v.id,9,6,'hold','Late appeal',null,gen_random_uuid(),true);
  begin perform tw_identity.workflow_test_erase(o,g,deletion,last_check,true);raise exception 'Hold ignored';exception when insufficient_privilege then null;end;
  perform tw_identity.workflow_retention_command(o,g,v.id,9,7,'release_hold','Resolved',null,gen_random_uuid(),true);
  begin perform tw_identity.workflow_test_erase(o,g,deletion,last_check,true);raise exception 'Old clearance revived';exception when insufficient_privilege then null;end;
  insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
   values(v.id,8,9,clock_timestamp()+interval '1 hour',now(),false,0,0,false) returning id into last_check;
  p:=tw_identity.workflow_test_erase(o,g,deletion,last_check,true);
  if p is distinct from tw_identity.workflow_test_erase(o,g,deletion,last_check,true)
   or not tw_identity.workflow_exact_keys(p,array['erasedAt','files','reference'])
   or p->>'files' is distinct from '0' or tw_identity.workflow_erasure_page(o,g,null,5)#>'{items,0}' is distinct from p
   or (select count(*) from tw_identity.audit where event='workflow_test_visit_erased')<>1
   or exists(select 1 from tw_identity.workflow_applications)
   or exists(select 1 from tw_identity.workflow_retention_events)
   or exists(select 1 from tw_identity.workflow_retention_checks)
   or exists(select 1 from tw_identity.workflow_submission_units)
   or exists(select 1 from tw_identity.workflow_decision_notices)
   or exists(select 1 from tw_identity.workflow_decision_reads)
   or exists(select 1 from tw_identity.workflow_status_links)
   or exists(select 1 from tw_identity.workflow_status_revocations)
   or exists(select 1 from tw_identity.workflow_erasure_scope)
   or tw_identity.workflow_shared_status(repeat('d',64)) is not null
  then raise exception 'Erasure residue or replay';end if;
  begin perform tw_identity.workflow_test_erase(o,g,deletion,review,true);raise exception 'Mismatched replay';exception when insufficient_privilege then null;end;
  perform admission_test.as_actor(2);
  if tw_identity.workflow_applicant_admission(o,g)->>'canStart' is distinct from 'false' then raise exception 'Repeat offered';end if;
  begin perform tw_identity.workflow_start(o,g,2,creation);raise exception 'Recreated erased application';exception when serialization_failure then null;end;
  begin perform tw_identity.workflow_start(o,g,2,gen_random_uuid());raise exception 'Repeat enrollment bypass';exception when serialization_failure then null;end;
 end;
end $$;
rollback;

-- Synthetic digests only. Exercise public reads with no authenticated actor.
begin;
do $$
declare v tw_identity.workflow_visits%rowtype;n tw_identity.workflow_decision_notices%rowtype;
 a text:=repeat('a',64);b text:=repeat('b',64);c text:=repeat('c',64);d text:=repeat('d',64);p jsonb;q jsonb;link uuid;role_name text;
begin
 select * into strict n from tw_identity.workflow_decision_notices;
 select * into strict v from tw_identity.workflow_visits where id=n.visit_id;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_table_privilege(role_name,'tw_identity.workflow_status_links','SELECT,INSERT,UPDATE,DELETE')
   or has_function_privilege(role_name,'tw_identity.workflow_shared_status(text)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_status_share(uuid,uuid,uuid,uuid,uuid,text,text,uuid,boolean)','EXECUTE')
  then raise exception 'Sharing rights exposed';end if;
 end loop;
 perform admission_test.as_actor(2);
 begin perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',a,null,true);
  raise exception 'Sharing default open';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_status_sharing_enabled=true where singleton;
 begin perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',a,null,true);
  raise exception 'Missing policy';exception when insufficient_privilege then null;end;
 insert into tw_identity.workflow_status_policies values(v.org_id,v.group_id,v.version);
 begin perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',a,null,false);
  raise exception 'Missing consent';exception when invalid_parameter_value then null;end;
 p:=tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',a,null,true);
 link:=(p->>'linkId')::uuid;
 if p ?| array['secret','token','token_digest'] or link is null then raise exception 'Private share receipt';end if;
 begin perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',b,null,true);
  raise exception 'Second simultaneous link';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{}',true);
 if tw_identity.workflow_shared_status(a) is distinct from '{"status":"approved"}'::jsonb
  or tw_identity.workflow_shared_status(b) is not null then raise exception 'Unexpected public projection';end if;
 perform admission_test.as_actor(4);
 begin perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'revoke',null,link,true);
  raise exception 'Wrong actor revoked';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(2);
 q:=tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'revoke',null,link,true);
 if q->>'linkId' is not null or tw_identity.workflow_shared_status(a) is not null or
  tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'revoke',null,link,true) is distinct from q
  or (select count(*) from tw_identity.audit where event='workflow_status_link_revoked')<>1
 then raise exception 'Revocation replay failed';end if;
 insert into tw_identity.workflow_status_links(visit_id,token_digest,issued_at,expires_at)
 values(v.id,b,now()-interval '2 hours',now()-interval '1 hour');
 if tw_identity.workflow_shared_status(b) is not null then raise exception 'Expired link';end if;
 perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',c,null,true);
 perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'revoke',null,link,true);
 if tw_identity.workflow_shared_status(c) is null then raise exception 'Older revocation removed replacement';end if;
 perform admission_test.as_actor(1);
 perform tw_identity.workflow_retention_command(v.org_id,v.group_id,v.id,v.revision,0,'archive','Review',null,gen_random_uuid(),true);
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,1,v.revision,now()+interval '1 hour',now(),false,0,0,false) returning id into link;
 p:=tw_identity.workflow_retention_page(v.org_id,v.group_id,'archived',null,5);
 if p#>'{items,0,blockers}' is distinct from '["live_links"]'::jsonb then raise exception 'Active share missing from review';end if;
 begin perform tw_identity.workflow_retention_command(v.org_id,v.group_id,v.id,v.revision,1,'request_deletion','Review',link,gen_random_uuid(),true);
  raise exception 'Deletion despite sharing';exception when insufficient_privilege then null;end;
 perform tw_identity.workflow_retention_command(v.org_id,v.group_id,v.id,v.revision,1,'hold','Hold',null,gen_random_uuid(),true);
 perform tw_identity.workflow_retention_command(v.org_id,v.group_id,v.id,v.revision,2,'release_hold','Release',null,gen_random_uuid(),true);
 if tw_identity.workflow_shared_status(c) is not null then raise exception 'Released hold revived link';end if;
 perform admission_test.as_actor(2);
 perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',d,null,true);
 delete from tw_identity.workflow_status_policies where group_id=v.group_id;
 insert into tw_identity.workflow_status_policies values(v.org_id,v.group_id,v.version);
 if tw_identity.workflow_shared_status(d) is not null then raise exception 'Policy change revived link';end if;
 perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',repeat('e',64),null,true);
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,3,v.revision,now()+interval '1 hour',now(),true,0,0,false);
 begin perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',repeat('f',64),null,true);
  raise exception 'External hold allowed sharing';exception when insufficient_privilege then null;end;
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,3,v.revision,now()+interval '1 hour',now(),false,0,0,false);
 if tw_identity.workflow_shared_status(repeat('e',64)) is not null then raise exception 'Cleared external hold revived link';end if;
 perform tw_identity.workflow_status_share(n.org_id,v.group_id,n.application_id,v.id,n.id,'create',repeat('f',64),null,true);
 update tw_identity.data_intake_gate set workflow_instances_enabled=false where singleton;
 if tw_identity.workflow_shared_status(repeat('f',64)) is not null then raise exception 'Inactive workflow exposed';end if;
 update tw_identity.data_intake_gate set workflow_instances_enabled=true,workflow_status_sharing_enabled=false where singleton;
 update tw_identity.data_intake_gate set workflow_status_sharing_enabled=true where singleton;
 if tw_identity.workflow_shared_status(repeat('f',64)) is not null then raise exception 'Shutdown revived link';end if;
end $$;
rollback;
