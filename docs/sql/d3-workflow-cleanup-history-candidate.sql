-- Private evidence for a frozen visit. A verified inventory concerns files
-- only. No content erasure, object deletion, grants or unfreezing here.
begin;
create table tw_identity.workflow_frozen_inventories(
 deletion_id uuid primary key references tw_identity.workflow_owner_deletions(id),
 check_id uuid not null references tw_identity.workflow_retention_checks(id),
 verified_by uuid not null references tw_identity.principals(id),
 verified_files integer not null check(verified_files>=0),
 verified_at timestamptz not null default clock_timestamp()
);
alter table tw_identity.workflow_frozen_inventories enable row level security;
revoke all on tw_identity.workflow_frozen_inventories from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_frozen_inventory_immutable before update or delete on tw_identity.workflow_frozen_inventories
 for each row execute function tw_identity.workflow_immutable_record();

create function tw_identity.workflow_frozen_context(p_deletion uuid) returns tw_identity.workflow_owner_deletions
language plpgsql security definer set search_path='' as $$
declare d tw_identity.workflow_owner_deletions%rowtype;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_frozen_cleanup_enabled for share;
 if not found then raise exception 'Cleanup disabled' using errcode='42501';end if;
 select * into d from tw_identity.workflow_owner_deletions where id=p_deletion;
 if not found or tw_identity.workflow_retention_owner(d.org_id,d.group_id) is distinct from d.requested_by
 then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.workflow_visits where id=d.visit_id and revision=d.requested_revision+1 for update;
 if not found then raise exception 'Visit unavailable' using errcode='42501';end if;
 return d;
end $$;

-- Reconcile every reservation, including cancelled and previously detached
-- uploads. A release row or a zero balance alone cannot establish absence.
create view tw_identity.workflow_disposal_evidence with (security_invoker=true) as
 select r.visit_id,r.id as reservation_id,r.expected_bytes,t.kind,a.deletion_id,a.check_id,
 case
  when t.kind='cancelled' then l.reason='never_claimed' and u.reservation_id is null
  when t.kind='owner_deletion' then l.reason='verified_absent' and f.reservation_id is not null
   and d.visit_id=r.visit_id and c.visit_id=r.visit_id and c.visit_revision=d.requested_revision+1
   and l.visit_revision=c.visit_revision and t.visit_revision=c.visit_revision
   and (l.step_revision,l.submission_revision)=(t.step_revision,t.submission_revision)
   and a.target=jsonb_build_object('deletionId',d.id,'checkId',c.id,'reservationId',r.id,
    'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,
    'objectId',r.object_id,'generation',f.generation,'attemptId',f.attempt_id,'bytes',r.expected_bytes)
  when t.kind in ('abandoned','detached') then l.reason='verified_absent' and s.reservation_id is not null
   and h.target @> jsonb_build_object('reservationId',r.id,'cleanupKey',t.cleanup_key,'fieldId',r.field_id,
    'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,
    'objectId',r.object_id,'generation',s.generation,'transferAttemptId',s.attempt_id,'state','removal_pending')
  else false end as proven
 from tw_identity.workflow_attachment_reservations r
 left join tw_identity.workflow_file_retirements t on t.reservation_id=r.id
 left join tw_identity.workflow_file_releases l on l.reservation_id=r.id
 left join tw_identity.workflow_upload_claims u on u.reservation_id=r.id
 left join tw_identity.workflow_stored_files s on s.reservation_id=r.id
 left join tw_identity.workflow_verified_files f on f.reservation_id=r.id
 left join tw_identity.workflow_file_absences h on h.reservation_id=r.id and
  (h.visit_revision,h.step_revision,h.submission_revision)=(l.visit_revision,l.step_revision,l.submission_revision)
 left join tw_identity.workflow_frozen_absences a on a.reservation_id=r.id
 left join tw_identity.workflow_owner_deletions d on d.id=a.deletion_id
 left join tw_identity.workflow_retention_checks c on c.id=a.check_id;
revoke all on tw_identity.workflow_disposal_evidence from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

-- An explicit read after a lost response needs only the durable job IDs.
-- Do not contact the provider or authorize another settlement.
create function tw_identity.workflow_frozen_receipt(p_deletion uuid,p_check uuid,p_reservation uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d tw_identity.workflow_owner_deletions%rowtype;e tw_identity.workflow_disposal_evidence%rowtype;
begin
 d:=tw_identity.workflow_frozen_context(p_deletion);
 select * into e from tw_identity.workflow_disposal_evidence where visit_id=d.visit_id and reservation_id=p_reservation;
 if not found or not exists(select 1 from tw_identity.workflow_retention_checks where id=p_check
  and visit_id=d.visit_id and visit_revision=d.requested_revision+1)
 then raise exception 'Receipt unavailable' using errcode='42501';end if;
 if e.kind is null then return null;end if;
 if e.proven is not true or e.kind<>'owner_deletion' or e.deletion_id is distinct from p_deletion or e.check_id is distinct from p_check
 then raise exception 'Receipt mismatch' using errcode='42501';end if;
 return jsonb_build_object('deletionId',d.id,'checkId',p_check,'reservationId',p_reservation,'bytes',e.expected_bytes,'state','released');
end $$;

create function tw_identity.workflow_verify_frozen_inventory(p_deletion uuid,p_check uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d tw_identity.workflow_owner_deletions%rowtype;v tw_identity.workflow_visits%rowtype;
 proof tw_identity.workflow_frozen_inventories%rowtype;item jsonb;unconfirmed int;files int;
begin
 d:=tw_identity.workflow_frozen_context(p_deletion);
 select * into proof from tw_identity.workflow_frozen_inventories where deletion_id=d.id;
 if found then
  if proof.check_id is distinct from p_check then raise exception 'Review changed' using errcode='40001';end if;
 else
  perform 1 from tw_identity.data_intake_gate where singleton and workflow_instances_enabled for share;
  if not found or not tw_identity.workflow_files_enabled() then raise exception 'Cleanup disabled' using errcode='42501';end if;
  select * into strict v from tw_identity.workflow_visits where id=d.visit_id;
  select count(*) filter(where proven is not true),count(*) filter(where kind<>'cancelled') into unconfirmed,files
   from tw_identity.workflow_disposal_evidence where visit_id=d.visit_id;
  item:=tw_identity.workflow_retention_item(v);
  if p_check is null or (item->>'checkId')::uuid is distinct from p_check
   or item->'blockers' is distinct from '["deletion_pending"]'::jsonb or unconfirmed<>0
   or (item->>'fileCount')::int<>0 or (item->>'chargedBytes')::bigint<>0
  then raise exception 'File verification incomplete' using errcode='42501';end if;
  insert into tw_identity.workflow_frozen_inventories(deletion_id,check_id,verified_by,verified_files)
   values(d.id,p_check,d.requested_by,files) returning * into proof;
  insert into tw_identity.audit(actor_id,org_id,event,target_id)
   values(d.requested_by,d.org_id,'workflow_frozen_inventory_verified',d.id);
 end if;
 return jsonb_build_object('files',proof.verified_files,'verifiedAt',proof.verified_at);
end $$;

-- Owners see only their group's retention events and aggregate file result.
-- Bind all pages to the same revision so a new hold cannot silently shift the list.
create function tw_identity.workflow_retention_history(p_org uuid,p_group uuid,p_visit uuid,p_revision integer,p_before integer,p_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid;rev int;items jsonb:='[]';e tw_identity.workflow_retention_events%rowtype;
 last_revision int;proof jsonb;pending boolean;
begin
 a:=tw_identity.workflow_retention_owner(p_org,p_group);
 if p_limit is null or p_limit not between 1 and 10 or p_revision is null or p_revision<0
  or (p_before is not null and p_before not between 2 and p_revision)
 then raise exception 'Invalid history page' using errcode='22023';end if;
 perform 1 from tw_identity.workflow_visits where org_id=p_org and group_id=p_group and id=p_visit
  and state in ('approved','rejected','transferred') for share;
 if not found then raise exception 'History unavailable' using errcode='42501';end if;
 select coalesce(max(revision),0) into rev from tw_identity.workflow_retention_events where visit_id=p_visit;
 if rev<>p_revision then raise exception 'History changed' using errcode='40001';end if;
 for e in select * from tw_identity.workflow_retention_events where visit_id=p_visit
  and (p_before is null or revision<p_before) order by revision desc limit p_limit loop
  last_revision:=e.revision;
  items:=items||jsonb_build_array(jsonb_build_object('revision',e.revision,'action',e.action,
   'reason',e.reason,'at',e.recorded_at,'byYou',e.actor_id=a));
 end loop;
 select true,case when i.deletion_id is not null then jsonb_build_object('files',i.verified_files,'verifiedAt',i.verified_at) end
  into pending,proof from tw_identity.workflow_owner_deletions d left join tw_identity.workflow_frozen_inventories i on i.deletion_id=d.id
  where d.visit_id=p_visit;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'visitId',p_visit,'revision',rev,
  'pending',coalesce(pending,false),'fileReview',proof,'items',items,'nextBefore',case when last_revision>1 then last_revision end);
end $$;
revoke all on function tw_identity.workflow_frozen_context(uuid),tw_identity.workflow_frozen_receipt(uuid,uuid,uuid),
 tw_identity.workflow_verify_frozen_inventory(uuid,uuid),tw_identity.workflow_retention_history(uuid,uuid,uuid,integer,integer,integer)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
