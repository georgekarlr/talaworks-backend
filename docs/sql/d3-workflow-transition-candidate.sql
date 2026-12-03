-- Private transition candidate. No grants or production activation.
begin;
alter table tw_identity.data_intake_gate add column workflow_transitions_enabled boolean not null default false;
-- Preserve submitted optional snapshots; closure is an independent immutable
-- disposition, not acceptance or deletion. Also records closure of drafts.
create table tw_identity.workflow_optional_closures(
 visit_id uuid not null,submission_id uuid not null,closed_by uuid not null references tw_identity.principals(id),
 closed_at timestamptz not null default clock_timestamp(),
 primary key(visit_id,submission_id),
 foreign key(visit_id,submission_id) references tw_identity.workflow_submission_units(visit_id,id)
);
-- Exact replay receipt is scoped only to the source visit. Never expose the
-- new destination visit/submission IDs to source staff.
create table tw_identity.workflow_transition_receipts(
 org_id uuid not null,visit_id uuid not null,step_instance_id uuid not null,request_key uuid not null,
 actor_id uuid not null references tw_identity.principals(id),route_id uuid not null,
 original_visit_revision integer not null check(original_visit_revision>0),
 original_step_revision integer not null check(original_step_revision>0),
 close_optional boolean not null,receipt jsonb not null check(jsonb_typeof(receipt)='object'),
 created_at timestamptz not null default clock_timestamp(),
 primary key(visit_id,request_key),unique(step_instance_id),
 foreign key(org_id,visit_id) references tw_identity.workflow_visits(org_id,id)
);
alter table tw_identity.workflow_optional_closures enable row level security;
alter table tw_identity.workflow_transition_receipts enable row level security;
revoke all on tw_identity.workflow_optional_closures,tw_identity.workflow_transition_receipts from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_optional_closure_immutable before update or delete on tw_identity.workflow_optional_closures for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_transition_receipt_immutable before update or delete on tw_identity.workflow_transition_receipts for each row execute function tw_identity.workflow_immutable_record();
-- A staff actor cannot satisfy the destination applicant eligibility check.
-- Check the actual application principal without impersonating their session.
create function tw_identity.workflow_destination_eligible(p_org uuid,p_group uuid,p_applicant uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.groups g join tw_identity.organizations o on o.id=g.org_id
 join tw_identity.group_intake_settings s on s.org_id=g.org_id and s.group_id=g.id
 join tw_identity.principals p on p.id=p_applicant
 join tw_identity.identities i on i.principal_id=p.id
 join auth.users u on u.id=p.id
 where g.org_id=p_org and g.id=p_group and g.status='active' and o.status='active' and p.state='active'
 and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=p.id::text and i.status='active'
 and u.email_confirmed_at is not null and u.email is not null and not u.is_anonymous and (u.banned_until is null or u.banned_until<now())
 and (s.eligibility_mode='open_authenticated' or exists(select 1 from tw_identity.group_applicants a where a.org_id=p_org and a.group_id=p_group and a.principal_id=p.id)))
$$;
create function tw_identity.workflow_transition(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_route uuid,p_visit_revision integer,p_step_revision integer,p_key uuid,p_close_optional boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();j tw_identity.workflow_applications%rowtype;v tw_identity.workflow_visits%rowtype;
 s tw_identity.workflow_step_instances%rowtype;r tw_identity.workflow_routes%rowtype;prior tw_identity.workflow_transition_receipts%rowtype;
 n tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;ns tw_identity.workflow_step_instances%rowtype;
 role_name text;optional_count bigint;next_state text;result jsonb;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_transitions_enabled for share;
 if not found then raise exception 'Transitions unavailable' using errcode='42501';end if;
 if p_key is null or p_route is null or p_visit_revision is null or p_step_revision is null or p_visit_revision<1 or p_step_revision<1 or p_close_optional is null then raise exception 'Invalid transition command' using errcode='22023';end if;
 -- The shared organization lock serializes all group operations. Resolve the
 -- immutable route from the exact source scope before locking destination.
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 role_name:=tw_identity.data_staff_role(p_org,p_group,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 select rr.* into r from tw_identity.workflow_routes rr join tw_identity.workflow_visits vv
 on (rr.org_id,rr.group_id,rr.version)=(vv.org_id,vv.group_id,vv.version)
 join tw_identity.workflow_step_instances ss on ss.visit_id=vv.id and ss.step_id=rr.step_id
 where vv.org_id=p_org and vv.group_id=p_group and vv.application_id=p_application and vv.id=p_visit and ss.id=p_step and rr.id=p_route
 and exists(select 1 from tw_identity.workflow_versions w where w.org_id=vv.org_id and w.group_id=vv.group_id and w.version=vv.version and w.sealed_at is not null);
 if not found then raise exception 'Route unavailable' using errcode='42501';end if;
 if r.kind<>'next_step' and role_name not in ('Owner','Manager','Approver') then raise exception 'Decision authority required' using errcode='42501';end if;
 if r.kind='next_group' then
  perform 1 from tw_identity.groups where org_id=p_org and id=r.target_group_id for update;
  if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 end if;
 select * into j from tw_identity.workflow_applications where org_id=p_org and id=p_application for update;
 if not found or j.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.workflow_visits where org_id=p_org and group_id=p_group and application_id=j.id and id=p_visit for update;
 if not found then raise exception 'Visit unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_visit_mutable(v.id);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.step_id is distinct from r.step_id or s.version is distinct from r.version then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into prior from tw_identity.workflow_transition_receipts where visit_id=v.id and request_key=p_key;
 if found then
  if prior.actor_id is distinct from a or prior.step_instance_id is distinct from s.id or prior.route_id is distinct from r.id
   or prior.original_visit_revision is distinct from p_visit_revision or prior.original_step_revision is distinct from p_step_revision or prior.close_optional is distinct from p_close_optional
  then raise exception 'Transition key conflict' using errcode='40001';end if;
  return prior.receipt;
 end if;
 if v.state<>'active' or s.state<>'in_review' then raise exception 'Transition unavailable' using errcode='42501';end if;
 if v.revision is distinct from p_visit_revision or s.revision is distinct from p_step_revision or greatest(v.revision,s.revision)>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not tw_identity.workflow_step_ready(v.id,s.id) then raise exception 'Required submissions not accepted' using errcode='42501';end if;
 -- Destination checks before any mutation, including exact admission, owner
 -- acceptance, actual applicant eligibility and no repeat in any journey.
 if r.kind='next_group' then
  if v.visit_number>=2147483647 or not tw_identity.workflow_route_is_accepted(p_org,p_group,v.version,s.step_id,r.id)
   or not tw_identity.workflow_destination_eligible(p_org,r.target_group_id,j.applicant_id)
   or not exists(select 1 from tw_identity.workflow_admissions x join tw_identity.workflow_versions y using(org_id,group_id,version) where x.org_id=p_org and x.group_id=r.target_group_id and x.version=r.target_version and y.sealed_at is not null)
   or exists(select 1 from tw_identity.intake_rule_versions where org_id=p_org and group_id=r.target_group_id)
   or exists(select 1 from tw_identity.workflow_visits q join tw_identity.workflow_applications z on z.id=q.application_id where q.org_id=p_org and q.group_id=r.target_group_id and z.applicant_id=j.applicant_id)
   then raise exception 'Destination unavailable' using errcode='42501';end if;
 elsif r.kind='next_step' then
  if s.sequence>=2147483647 or not exists(select 1 from tw_identity.workflow_steps x join tw_identity.workflow_steps y using(org_id,group_id,version) where x.org_id=p_org and x.group_id=p_group and x.version=v.version and x.id=r.target_step_id and y.id=s.step_id and x.position>y.position) then raise exception 'Step route unavailable' using errcode='42501';end if;
 end if;
 select count(*) into optional_count from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 if optional_count>0 and not p_close_optional then raise exception 'Explicit optional closure required' using errcode='22023';end if;
 if exists(select 1 from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft') and revision>=2147483647) then raise exception 'Revision exhausted' using errcode='40001';end if;
 -- Record dispositions even for already submitted optional content, retaining
 -- original answers and timestamps. Unsubmitted units become cancelled.
 insert into tw_identity.workflow_optional_closures(visit_id,submission_id,closed_by)
 select v.id,id,a from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 update tw_identity.workflow_submission_units set state='cancelled',revision=revision+1 where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft');
 next_state:=case r.kind when 'reject' then 'rejected' else 'completed' end;
 update tw_identity.workflow_step_instances set state=next_state,revision=revision+1 where id=s.id returning * into s;
 update tw_identity.workflow_visits set revision=revision+1,state=case r.kind when 'approve' then 'approved' when 'reject' then 'rejected' when 'next_group' then 'transferred' else 'active' end where id=v.id returning * into v;
 if r.kind='next_step' then
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'step_changed','completed');
  u:=tw_identity.workflow_open_step(v,r.target_step_id,s.sequence+1);
  select * into strict ns from tw_identity.workflow_step_instances where id=u.step_instance_id;
 elsif r.kind='next_group' then
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'group_changed','transferred');
  insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(v.org_id,v.application_id,r.target_group_id,r.target_version,v.visit_number+1) returning * into n;
  u:=tw_identity.workflow_open_step(n,r.target_step_id,1);
 else
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'status_changed',v.state);
 end if;
 result:=jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'visitRevision',v.revision,'stepInstanceId',s.id,'stepRevision',s.revision,
 'routeId',r.id,'outcome',r.kind,'visitState',v.state,'stepState',s.state,'optionalClosed',optional_count,
 'next',case when r.kind='next_step' then tw_identity.workflow_unit_receipt(v,ns,u) else null end);
 insert into tw_identity.workflow_transition_receipts(org_id,visit_id,step_instance_id,request_key,actor_id,route_id,original_visit_revision,original_step_revision,close_optional,receipt)
 values(p_org,v.id,s.id,p_key,a,r.id,p_visit_revision,p_step_revision,p_close_optional,result);
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'workflow_transition_'||r.kind,v.id);
 return result;
end $$;
revoke all on function tw_identity.workflow_destination_eligible(uuid,uuid,uuid),tw_identity.workflow_transition(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,uuid,boolean) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
