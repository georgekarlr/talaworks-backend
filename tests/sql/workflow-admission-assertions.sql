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
