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
  if has_table_privilege(role_name,'tw_identity.workflow_retention_events','SELECT,INSERT,UPDATE,DELETE')
   or has_table_privilege(role_name,'tw_identity.workflow_retention_checks','SELECT,INSERT,UPDATE,DELETE')
   or has_function_privilege(role_name,'tw_identity.workflow_retention_command(uuid,uuid,uuid,integer,integer,text,text,uuid,uuid,boolean)','execute')
   or has_function_privilege(role_name,'tw_identity.workflow_retention_page(uuid,uuid,text,uuid,integer)','execute')
  then raise exception 'Retention rights exposed';end if;
 end loop;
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
 perform admission_test.as_actor(2);
 if jsonb_array_length(tw_identity.workflow_my_decisions(o,null,5)->'items')<>0 then raise exception 'Frozen approval visible';end if;
end $$;
rollback;
