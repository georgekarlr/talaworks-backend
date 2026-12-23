-- Owner review of closed visits. Archive and hold changes are independent
-- of the application decision. No erasure, provider calls or quota release.
begin;
alter table tw_identity.data_intake_gate add column workflow_retention_enabled boolean not null default false;

create table tw_identity.workflow_retention_events(
 visit_id uuid not null references tw_identity.workflow_visits(id),
 revision integer not null check(revision>0),visit_revision integer not null,
 actor_id uuid not null references tw_identity.principals(id),request_key uuid not null,
 action text not null check(action in ('archive','restore','hold','release_hold','request_deletion')),
 reason text not null check(length(btrim(reason)) between 1 and 500),
 state text not null check(state in ('closed','archived','deletion_pending')),
 hold_reason text,check_id uuid,recorded_at timestamptz not null default clock_timestamp(),
 primary key(visit_id,revision),unique(actor_id,request_key)
);
-- Trusted input only. The reviewer must combine all applicable deadlines
-- (including notice periods), holds, live links, references and unsettled
-- operations. Missing, expired or superseded checks never authorize a freeze.
create table tw_identity.workflow_retention_checks(
 id uuid primary key default gen_random_uuid(),check_order bigint generated always as identity unique,
 visit_id uuid not null references tw_identity.workflow_visits(id),
 revision integer not null,visit_revision integer not null,
 checked_at timestamptz not null default clock_timestamp(),valid_until timestamptz not null,
 retain_until timestamptz not null,external_hold boolean not null,active_links integer not null check(active_links>=0),
 shared_references integer not null check(shared_references>=0),unsettled boolean not null,
 check(valid_until>checked_at),
 foreign key(visit_id,revision) references tw_identity.workflow_retention_events(visit_id,revision)
);
create index workflow_retention_latest on tw_identity.workflow_retention_checks(visit_id,revision,check_order desc);
alter table tw_identity.workflow_retention_events add foreign key(check_id) references tw_identity.workflow_retention_checks(id);
alter table tw_identity.workflow_retention_events enable row level security;
alter table tw_identity.workflow_retention_checks enable row level security;
revoke all on tw_identity.workflow_retention_events,tw_identity.workflow_retention_checks from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_retention_event_immutable before update or delete on tw_identity.workflow_retention_events
 for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_retention_check_immutable before update or delete on tw_identity.workflow_retention_checks
 for each row execute function tw_identity.workflow_immutable_record();

create trigger workflow_hold_revoke after insert on tw_identity.workflow_retention_events
 for each row when (new.action='hold') execute function tw_identity.workflow_close_status_links();
create trigger workflow_external_hold_revoke after insert on tw_identity.workflow_retention_checks
 for each row when (new.external_hold) execute function tw_identity.workflow_close_status_links();

-- Serialize trusted check publication with changes to the same visit.
create function tw_identity.workflow_guard_retention_check() returns trigger
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;e tw_identity.workflow_retention_events%rowtype;
begin
 select * into strict v from tw_identity.workflow_visits where id=new.visit_id for update;
 select * into e from tw_identity.workflow_retention_events where visit_id=v.id order by revision desc limit 1;
 if not found or e.state not in ('archived','deletion_pending') or e.revision<>new.revision or new.visit_revision<>v.revision
  or new.checked_at>clock_timestamp() or not isfinite(new.valid_until) or not isfinite(new.retain_until)
  or (e.state='deletion_pending')<>exists(select 1 from tw_identity.workflow_owner_deletions where visit_id=v.id)
  or (e.state='deletion_pending' and new.checked_at<e.recorded_at)
  or exists(select 1 from tw_identity.workflow_retention_checks c where c.visit_id=v.id
     and (c.check_order>=new.check_order or c.checked_at>new.checked_at))
 then raise exception 'Retention check unavailable' using errcode='42501';end if;
 return new;
end $$;
create trigger workflow_check_scope before insert on tw_identity.workflow_retention_checks
 for each row execute function tw_identity.workflow_guard_retention_check();

create function tw_identity.workflow_retention_owner(p_org uuid,p_group uuid) returns uuid
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_retention_enabled for share;
 if not found then raise exception 'Retention unavailable' using errcode='42501';end if;
 perform tw_identity.group_directory_lock(p_org,a);
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and owner_id=a and status in ('active','paused') for update;
 if not found or tw_identity.data_staff_role(p_org,p_group,a) is distinct from 'Owner'
 then raise exception 'Owner access required' using errcode='42501';end if;
 return a;
end $$;

-- Called only for an authorized closed visit. A page is advisory. Rebuild
-- the same projection under the visit lock before every owner command.
create function tw_identity.workflow_retention_item(v tw_identity.workflow_visits) returns jsonb
language plpgsql security definer set search_path='' as $$
declare e tw_identity.workflow_retention_events%rowtype;c tw_identity.workflow_retention_checks%rowtype;
 st text;blocks text[]:='{}';files int;charged bigint;writing boolean;closed_at timestamptz;label text;ref text;
begin
 if v.state not in ('approved','rejected','transferred') then raise exception 'Visit still active' using errcode='42501';end if;
 select t.created_at,w.title,upper(left(replace(t.outcome_event_id::text,'-',''),12)) into strict closed_at,label,ref
 from tw_identity.workflow_transition_receipts t join tw_identity.workflow_versions w
  on (w.org_id,w.group_id,w.version)=(v.org_id,v.group_id,v.version)
 where t.visit_id=v.id and t.receipt->>'visitState'=v.state;
 select * into e from tw_identity.workflow_retention_events where visit_id=v.id order by revision desc limit 1;
 st:=coalesce(e.state,'closed');
 if exists(select 1 from tw_identity.workflow_owner_deletions where visit_id=v.id) then st:='deletion_pending';end if;
 select * into c from tw_identity.workflow_retention_checks where visit_id=v.id and revision=e.revision and visit_revision=v.revision
  order by check_order desc limit 1;
 select count(*),coalesce(sum(r.expected_bytes),0),coalesce(bool_or(f.reservation_id is null),false) into files,charged,writing
 from tw_identity.workflow_attachment_reservations r
 left join tw_identity.workflow_verified_files f on f.reservation_id=r.id
 where r.visit_id=v.id and not exists(select 1 from tw_identity.workflow_file_releases l where l.reservation_id=r.id);
 if st<>'archived' then blocks:=array_append(blocks,st);end if;
 if e.hold_reason is not null then blocks:=array_append(blocks,'owner_hold');end if;
 if writing then blocks:=array_append(blocks,'unresolved_file');end if;
 if st in ('archived','deletion_pending') then
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and workflow_owner_deletion_enabled)
   then blocks:=array_append(blocks,'disabled');end if;
  if (tw_identity.workflow_live_status_link(v.id)).id is not null or c.active_links>0 then blocks:=array_append(blocks,'live_links');end if;
  if c.id is null or c.valid_until<=clock_timestamp() then blocks:=array_append(blocks,'review_required');
  else
   if c.retain_until>clock_timestamp() then blocks:=array_append(blocks,'deadline');end if;
   if c.external_hold then blocks:=array_append(blocks,'external_hold');end if;
   if c.shared_references>0 then blocks:=array_append(blocks,'shared_files');end if;
   if c.unsettled then blocks:=array_append(blocks,'unsettled');end if;
  end if;
 end if;
 return jsonb_build_object('visitId',v.id,'visitRevision',v.revision,'revision',coalesce(e.revision,0),'state',st,
  'reference',ref,'title',label,'version',v.version,'outcome',v.state,'closedAt',closed_at,'holdReason',e.hold_reason,
  'checkId',c.id,'retainUntil',c.retain_until,'fileCount',files,'chargedBytes',charged,'blockers',blocks);
end $$;

create function tw_identity.workflow_retention_page(p_org uuid,p_group uuid,p_state text,p_after uuid,p_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;items jsonb:='[]';last_id uuid;more boolean:=false;
begin
 perform tw_identity.workflow_retention_owner(p_org,p_group);
 if p_state is null or p_state not in ('closed','archived','deletion_pending') or p_limit is null or p_limit not between 1 and 10
 then raise exception 'Invalid retention page' using errcode='22023';end if;
 for v in select x.* from tw_identity.workflow_visits x left join lateral
  (select state from tw_identity.workflow_retention_events where visit_id=x.id order by revision desc limit 1) e on true
  left join tw_identity.workflow_owner_deletions d on d.visit_id=x.id
  where x.org_id=p_org and x.group_id=p_group and x.state in ('approved','rejected','transferred')
   and (p_after is null or x.id>p_after)
   and (case when d.id is not null then 'deletion_pending' else coalesce(e.state,'closed') end)=p_state
  order by x.id limit p_limit+1 loop
  if jsonb_array_length(items)=p_limit then more:=true;exit;end if;
  items:=items||jsonb_build_array(tw_identity.workflow_retention_item(v));last_id:=v.id;
 end loop;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'state',p_state,'items',items,'nextAfter',case when more then last_id end);
end $$;

-- Even a call through the legacy private entry point needs the matching
-- authorized request. The nested insert and visit update roll back together.
create function tw_identity.workflow_require_retention_request() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from tw_identity.workflow_retention_events e join tw_identity.workflow_retention_checks c on c.id=e.check_id
  where e.visit_id=new.visit_id and e.actor_id=new.requested_by and e.request_key=new.request_key
   and e.visit_revision=new.requested_revision and e.action='request_deletion' and c.valid_until>clock_timestamp())
 then raise exception 'Retention review required' using errcode='42501';end if;
 return new;
end $$;
create trigger workflow_owner_freeze_guard before insert on tw_identity.workflow_owner_deletions
 for each row execute function tw_identity.workflow_require_retention_request();

create function tw_identity.workflow_retention_command(p_org uuid,p_group uuid,p_visit uuid,p_vr integer,p_revision integer,
 p_action text,p_reason text,p_check uuid,p_key uuid,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid;v tw_identity.workflow_visits%rowtype;e tw_identity.workflow_retention_events%rowtype;
 item jsonb;st text;hold text;
begin
 a:=tw_identity.workflow_retention_owner(p_org,p_group);
 if p_confirm is distinct from true or p_key is null or p_action is null
  or p_action not in ('archive','restore','hold','release_hold','request_deletion')
  or p_reason is null or length(p_reason) not between 1 and 500 or p_reason !~ '[^[:space:]]'
  or (p_action='request_deletion')<>(p_check is not null)
 then raise exception 'Review and confirmation required' using errcode='22023';end if;
 select * into v from tw_identity.workflow_visits where org_id=p_org and group_id=p_group and id=p_visit for update;
 if not found then raise exception 'Visit unavailable' using errcode='42501';end if;
 select * into e from tw_identity.workflow_retention_events where actor_id=a and request_key=p_key;
 if found then
  if (e.visit_id,e.visit_revision,e.revision-1,e.action,e.reason,e.check_id) is distinct from (p_visit,p_vr,p_revision,p_action,p_reason,p_check)
  then raise exception 'Request conflict' using errcode='40001';end if;
 else
  item:=tw_identity.workflow_retention_item(v);st:=item->>'state';hold:=item->>'holdReason';
  if v.revision is distinct from p_vr or (item->>'revision')::int is distinct from p_revision or p_revision>=2147483647
   then raise exception 'Retention revision changed' using errcode='40001';end if;
  if st='deletion_pending' and p_action not in ('hold','release_hold') then raise exception 'Deletion already pending' using errcode='42501';end if;
  if p_action='archive' and st='closed' then st:='archived';
  elsif p_action='restore' and st='archived' then st:='closed';
  elsif p_action='hold' and hold is null then hold:=p_reason;
  elsif p_action='release_hold' and hold is not null then hold:=null;
  elsif p_action='request_deletion' and st='archived' and item->'blockers'='[]'::jsonb and (item->>'checkId')::uuid=p_check
   then st:='deletion_pending';
  else raise exception 'Retention action blocked' using errcode='42501';end if;
  insert into tw_identity.workflow_retention_events(visit_id,revision,visit_revision,actor_id,request_key,action,reason,state,hold_reason,check_id)
   values(v.id,p_revision+1,v.revision,a,p_key,p_action,p_reason,st,hold,p_check) returning * into e;
  if p_action='request_deletion' then
   perform tw_identity.workflow_request_owner_deletion(p_org,p_group,v.id,p_vr,p_key,true);
  end if;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'workflow_retention_'||p_action,v.id);
 end if;
 return jsonb_build_object('visitId',v.id,'revision',e.revision,'action',e.action,'state',e.state,
  'held',e.hold_reason is not null,'requestKey',e.request_key);
end $$;
revoke all on function tw_identity.workflow_guard_retention_check(),tw_identity.workflow_retention_owner(uuid,uuid),
 tw_identity.workflow_retention_item(tw_identity.workflow_visits),tw_identity.workflow_retention_page(uuid,uuid,text,uuid,integer),
 tw_identity.workflow_require_retention_request(),
 tw_identity.workflow_retention_command(uuid,uuid,uuid,integer,integer,text,text,uuid,uuid,boolean)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
