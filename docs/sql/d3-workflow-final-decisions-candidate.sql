-- Private candidate. Record one applicant notice atomically with a final
-- transition. No email, public verification endpoint or operational grants.
begin;
alter table tw_identity.data_intake_gate add column workflow_decisions_enabled boolean not null default false;

create table tw_identity.workflow_decision_notices(
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null,application_id uuid not null unique,visit_id uuid not null unique,
 applicant_id uuid not null references tw_identity.principals(id),
 request_key uuid not null,group_name text not null,
 outcome text not null check(outcome in ('approved','rejected')),
 issued_at timestamptz not null,approval_reference uuid unique,
 foreign key(org_id,application_id) references tw_identity.workflow_applications(org_id,id),
 foreign key(org_id,visit_id) references tw_identity.workflow_visits(org_id,id),
 foreign key(visit_id,request_key) references tw_identity.workflow_transition_receipts(visit_id,request_key),
 check((outcome='approved')=(approval_reference is not null))
);
create index workflow_notice_page on tw_identity.workflow_decision_notices(org_id,applicant_id,issued_at desc,id desc);
create table tw_identity.workflow_decision_reads(
 notice_id uuid primary key references tw_identity.workflow_decision_notices(id),
 read_at timestamptz not null default clock_timestamp()
);
alter table tw_identity.workflow_decision_notices enable row level security;
alter table tw_identity.workflow_decision_reads enable row level security;
revoke all on tw_identity.workflow_decision_notices,tw_identity.workflow_decision_reads
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_notice_immutable before update or delete on tw_identity.workflow_decision_notices
 for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_read_immutable before update or delete on tw_identity.workflow_decision_reads
 for each row execute function tw_identity.workflow_immutable_record();

-- The authoritative transition already verifies eligibility, step assignments
-- and required evidence. A replay returns its existing receipt before INSERT.
create function tw_identity.workflow_issue_decision() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.receipt->>'outcome' not in ('approve','reject') then return new;end if;
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_decisions_enabled for share;
 if not found then return new;end if;
 insert into tw_identity.workflow_decision_notices(org_id,application_id,visit_id,applicant_id,request_key,group_name,outcome,issued_at,approval_reference)
 select v.org_id,v.application_id,v.id,a.applicant_id,new.request_key,g.name,v.state,new.created_at,
  case when v.state='approved' then gen_random_uuid() end
 from tw_identity.workflow_visits v
 join tw_identity.workflow_applications a on a.org_id=v.org_id and a.id=v.application_id
 join tw_identity.groups g on g.org_id=v.org_id and g.id=v.group_id
 join tw_identity.workflow_chat_entries e on e.visit_id=v.id and e.step_instance_id=new.step_instance_id and e.id=new.outcome_event_id
 where v.id=new.visit_id and v.org_id=new.org_id and e.kind='status_changed' and e.official_status=v.state
  and v.state=case new.receipt->>'outcome' when 'approve' then 'approved' else 'rejected' end
  and v.state=new.receipt->>'visitState' and v.application_id::text=new.receipt->>'applicationId';
 if not found then raise exception 'Final outcome mismatch' using errcode='40001';end if;
 return new;
end $$;
create trigger workflow_issue_decision after insert on tw_identity.workflow_transition_receipts
 for each row execute function tw_identity.workflow_issue_decision();

create function tw_identity.workflow_require_decisions() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_decisions_enabled for share;
 if not found then raise exception 'Decisions unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_history();
end $$;

-- Eligibility is checked on every page. Only the applicant may see the
-- summary. Directions and the printable reference require a separate read.
create function tw_identity.workflow_my_decisions(p_org uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();cursor_time timestamptz;items jsonb;next_id uuid;
begin
 perform tw_identity.workflow_require_decisions();
 if p_limit is null or p_limit not between 1 and 10 then raise exception 'Invalid page' using errcode='22023';end if;
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Decisions unavailable' using errcode='42501';end if;
 if p_after is not null then
  select issued_at into cursor_time from tw_identity.workflow_decision_notices where id=p_after and org_id=p_org and applicant_id=a;
  if not found then raise exception 'Decisions unavailable' using errcode='42501';end if;
 end if;
 with page as (
  select n.*,v.group_id,w.title,v.version,(r.notice_id is not null) as seen
  from tw_identity.workflow_decision_notices n
  join tw_identity.workflow_visits v on v.id=n.visit_id and v.application_id=n.application_id and v.state=n.outcome
  join tw_identity.workflow_versions w on (w.org_id,w.group_id,w.version)=(v.org_id,v.group_id,v.version)
  left join tw_identity.workflow_decision_reads r on r.notice_id=n.id
  where n.org_id=p_org and n.applicant_id=a and (p_after is null or (n.issued_at,n.id)<(cursor_time,p_after))
   and tw_identity.workflow_destination_eligible(p_org,v.group_id,a)
   and not exists(select 1 from tw_identity.workflow_owner_deletions d where d.visit_id=v.id)
  order by n.issued_at desc,n.id desc limit p_limit+1
 ), ranked as (select *,row_number() over(order by issued_at desc,id desc) as pos from page)
 select coalesce(jsonb_agg(jsonb_build_object('noticeId',id,'applicationId',application_id,'visitId',visit_id,'groupId',group_id,
  'groupName',group_name,'version',version,'title',title,'outcome',outcome,'issuedAt',issued_at,'read',seen)
  order by pos) filter(where pos<=p_limit),'[]'::jsonb),
  case when count(*)>p_limit then (array_agg(id order by pos))[p_limit] end into items,next_id from ranked;
 return jsonb_build_object('organizationId',p_org,'items',items,'nextAfter',next_id);
end $$;

-- Acknowledgement is explicit and idempotent. It changes neither the
-- decision nor any workflow revision. Never treat fetching as a read mark.
create function tw_identity.workflow_decision_detail(p_org uuid,p_group uuid,p_app uuid,p_visit uuid,p_notice uuid,p_mark_read boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;n tw_identity.workflow_decision_notices%rowtype;
 directions text;title text;seen boolean;
begin
 perform tw_identity.workflow_require_decisions();
 v:=tw_identity.workflow_history_context(p_org,p_group,p_app,p_visit,'applicant');
 select * into n from tw_identity.workflow_decision_notices where id=p_notice and org_id=p_org and application_id=p_app
  and visit_id=v.id and applicant_id=tw_identity.actor() and outcome=v.state;
 if not found or p_mark_read is null then raise exception 'Decision unavailable' using errcode='42501';end if;
 select w.title,e.outcome_directions into strict title,directions
 from tw_identity.workflow_transition_receipts t
 join tw_identity.workflow_chat_entries e on e.id=t.outcome_event_id and e.visit_id=t.visit_id and e.step_instance_id=t.step_instance_id
 join tw_identity.workflow_versions w on (w.org_id,w.group_id,w.version)=(v.org_id,v.group_id,v.version)
 where t.visit_id=v.id and t.request_key=n.request_key and e.kind='status_changed' and e.official_status=n.outcome;
 if p_mark_read then
  insert into tw_identity.workflow_decision_reads(notice_id) values(n.id) on conflict do nothing;
 end if;
 seen:=exists(select 1 from tw_identity.workflow_decision_reads where notice_id=n.id);
 return jsonb_build_object('organizationId',p_org,'groupId',v.group_id,'applicationId',p_app,'visitId',v.id,
  'noticeId',n.id,'title',title,'groupName',n.group_name,'version',v.version,'outcome',n.outcome,'issuedAt',n.issued_at,
  'directions',directions,'read',seen,'approvalReference',upper(replace(n.approval_reference::text,'-','')));
end $$;
revoke all on function tw_identity.workflow_issue_decision(),tw_identity.workflow_require_decisions(),
 tw_identity.workflow_my_decisions(uuid,uuid,integer),tw_identity.workflow_decision_detail(uuid,uuid,uuid,uuid,uuid,boolean)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
