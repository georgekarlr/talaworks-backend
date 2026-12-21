-- Status only. No file, approval record, tracking reference or identity
-- can be used as a bearer credential. Apply together with retention.
begin;
alter table tw_identity.data_intake_gate add column workflow_status_sharing_enabled boolean not null default false;

-- Trusted opt-in for a specific organization, group and sealed version.
-- No policies are seeded in a live environment.
create table tw_identity.workflow_status_policies(
 org_id uuid not null,group_id uuid not null,version integer not null,
 primary key(org_id,group_id,version),
 foreign key(org_id,group_id,version) references tw_identity.workflow_versions(org_id,group_id,version)
);
create table tw_identity.workflow_status_links(
 id uuid primary key default gen_random_uuid(),
 visit_id uuid not null references tw_identity.workflow_decision_notices(visit_id),
 token_digest text not null unique check(token_digest ~ '^[0-9a-f]{64}$'),
 issued_at timestamptz not null default clock_timestamp(),
 expires_at timestamptz not null,
 check(expires_at>issued_at and expires_at<=issued_at+interval '24 hours')
);
create index workflow_status_live on tw_identity.workflow_status_links(visit_id,expires_at desc);
create table tw_identity.workflow_status_revocations(
 link_id uuid primary key references tw_identity.workflow_status_links(id),
 cause text not null check(cause in ('applicant','hold','policy')),
 revoked_at timestamptz not null default clock_timestamp()
);
alter table tw_identity.workflow_status_policies enable row level security;
alter table tw_identity.workflow_status_links enable row level security;
alter table tw_identity.workflow_status_revocations enable row level security;
revoke all on tw_identity.workflow_status_policies,tw_identity.workflow_status_links,tw_identity.workflow_status_revocations
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_status_link_immutable before update or delete on tw_identity.workflow_status_links
 for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_status_revocation_immutable before update or delete on tw_identity.workflow_status_revocations
 for each row execute function tw_identity.workflow_immutable_record();

create function tw_identity.workflow_live_status_link(p_visit uuid) returns tw_identity.workflow_status_links
language sql security definer set search_path='' as $$
 select l.* from tw_identity.workflow_status_links l where l.visit_id=p_visit and l.expires_at>clock_timestamp()
  and not exists(select 1 from tw_identity.workflow_status_revocations r where r.link_id=l.id)
 order by l.expires_at desc limit 1
$$;

-- Policy removal and owner holds permanently invalidate outstanding links.
create function tw_identity.workflow_close_status_links() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='data_intake_gate' then
  insert into tw_identity.workflow_status_revocations(link_id,cause)
   select id,'policy' from tw_identity.workflow_status_links where expires_at>clock_timestamp()
   on conflict do nothing;
 elsif tg_op='DELETE' then
  insert into tw_identity.workflow_status_revocations(link_id,cause)
  select l.id,'policy' from tw_identity.workflow_status_links l join tw_identity.workflow_visits v on v.id=l.visit_id
   where (v.org_id,v.group_id,v.version)=(old.org_id,old.group_id,old.version) and l.expires_at>clock_timestamp()
   on conflict do nothing;
 else
  insert into tw_identity.workflow_status_revocations(link_id,cause)
   select id,'hold' from tw_identity.workflow_status_links where visit_id=new.visit_id and expires_at>clock_timestamp()
   on conflict do nothing;
 end if;
 return null;
end $$;
create trigger workflow_sharing_shutdown after update of workflow_status_sharing_enabled on tw_identity.data_intake_gate
 for each row when (old.workflow_status_sharing_enabled and not new.workflow_status_sharing_enabled)
 execute function tw_identity.workflow_close_status_links();
create trigger workflow_policy_revoke after delete on tw_identity.workflow_status_policies
 for each row execute function tw_identity.workflow_close_status_links();
create trigger workflow_policy_replace before update on tw_identity.workflow_status_policies
 for each row execute function tw_identity.workflow_immutable_record();

-- Recheck current authorization on issue and each public read. Retention
-- tables are installed in the following migration before enabling the gate.
create function tw_identity.workflow_status_allowed(v tw_identity.workflow_visits,p_applicant uuid) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if v.state not in ('approved','rejected') or tw_identity.workflow_destination_eligible(v.org_id,v.group_id,p_applicant) is distinct from true
  or exists(select 1 from tw_identity.workflow_owner_deletions where visit_id=v.id)
  or exists(select 1 from tw_identity.workflow_retention_events where visit_id=v.id and hold_reason is not null
    and revision=(select max(revision) from tw_identity.workflow_retention_events where visit_id=v.id))
  or coalesce((select external_hold from tw_identity.workflow_retention_checks where visit_id=v.id order by check_order desc limit 1),false)
 then return false;end if;
 perform 1 from tw_identity.workflow_status_policies where (org_id,group_id,version)=(v.org_id,v.group_id,v.version) for share;
 return found;
end $$;

-- Authenticated applicant command. A token is generated in the private
-- adapter and only its digest reaches this function. No implicit rotation.
create function tw_identity.workflow_status_share(p_org uuid,p_group uuid,p_app uuid,p_visit uuid,p_notice uuid,
 p_action text,p_digest text,p_link uuid,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;l tw_identity.workflow_status_links%rowtype;
 a uuid:=tw_identity.actor();allowed boolean;issued timestamptz;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_status_sharing_enabled and workflow_decisions_enabled for share;
 if not found then raise exception 'Sharing unavailable' using errcode='42501';end if;
 if p_action is null or p_action not in ('inspect','create','revoke')
  or p_confirm is distinct from (p_action<>'inspect')
  or (p_action='create')<>(p_digest is not null) or (p_action='revoke')<>(p_link is not null)
 then raise exception 'Invalid sharing action' using errcode='22023';end if;
 v:=tw_identity.workflow_history_context(p_org,p_group,p_app,p_visit,'applicant');
 perform 1 from tw_identity.workflow_decision_notices where id=p_notice and visit_id=p_visit and org_id=p_org
  and application_id=p_app and applicant_id=a and outcome=v.state;
 if not found then raise exception 'Sharing unavailable' using errcode='42501';end if;
 l:=tw_identity.workflow_live_status_link(p_visit);
 allowed:=tw_identity.workflow_status_allowed(v,a);
 if p_action='create' then
  if not allowed or l.id is not null then raise exception 'Link unavailable' using errcode='42501';end if;
  issued:=clock_timestamp();
  insert into tw_identity.workflow_status_links(visit_id,token_digest,issued_at,expires_at)
   values(p_visit,p_digest,issued,issued+interval '24 hours') returning * into l;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'workflow_status_link_created',l.id);
 elsif p_action='revoke' then
  perform 1 from tw_identity.workflow_status_links where id=p_link and visit_id=p_visit;
  if not found then raise exception 'Link unavailable' using errcode='42501';end if;
  insert into tw_identity.workflow_status_revocations(link_id,cause) values(p_link,'applicant') on conflict do nothing;
  if found then insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'workflow_status_link_revoked',p_link);end if;
  l:=tw_identity.workflow_live_status_link(p_visit);
 end if;
 return jsonb_build_object('noticeId',p_notice,'visitId',p_visit,'allowed',allowed,'linkId',l.id,'expiresAt',l.expires_at);
end $$;

-- This resolver is private to the status adapter. All denials have one
-- public representation and reveal no data about other visits.
create function tw_identity.workflow_shared_status(p_digest text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare n tw_identity.workflow_decision_notices%rowtype;v tw_identity.workflow_visits%rowtype;l tw_identity.workflow_status_links%rowtype;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_status_sharing_enabled and workflow_decisions_enabled and workflow_history_enabled
  and workflow_instances_enabled for share;
 if not found then return null;end if;
 select d.* into n from tw_identity.workflow_status_links x join tw_identity.workflow_decision_notices d on d.visit_id=x.visit_id where x.token_digest=p_digest;
 if not found then return null;end if;
 select * into v from tw_identity.workflow_visits where id=n.visit_id and org_id=n.org_id and application_id=n.application_id and state=n.outcome for share;
 if not found or not tw_identity.workflow_status_allowed(v,n.applicant_id) then return null;end if;
 l:=tw_identity.workflow_live_status_link(v.id);
 if l.token_digest is distinct from p_digest or l.id is null then return null;end if;
 return jsonb_build_object('status',n.outcome);
end $$;
revoke all on function tw_identity.workflow_live_status_link(uuid),tw_identity.workflow_close_status_links(),
 tw_identity.workflow_status_allowed(tw_identity.workflow_visits,uuid),
 tw_identity.workflow_status_share(uuid,uuid,uuid,uuid,uuid,text,text,uuid,boolean),tw_identity.workflow_shared_status(text)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
