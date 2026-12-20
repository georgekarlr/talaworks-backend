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
