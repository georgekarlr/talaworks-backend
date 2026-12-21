-- Local candidate for settling a frozen file after verified absence.
-- Never deletes an object, unfreezes a visit or grants a browser role access.
begin;
alter table tw_identity.data_intake_gate add column workflow_frozen_cleanup_enabled boolean not null default false;
alter table tw_identity.workflow_file_retirements drop constraint workflow_file_retirements_kind_check,
 add constraint workflow_file_retirements_kind_check check(kind in ('cancelled','detached','abandoned','owner_deletion'));

create table tw_identity.workflow_frozen_absences(
 reservation_id uuid primary key references tw_identity.workflow_verified_files(reservation_id),
 deletion_id uuid not null references tw_identity.workflow_owner_deletions(id),
 check_id uuid not null references tw_identity.workflow_retention_checks(id),
 target jsonb not null,confirmed_at timestamptz not null default clock_timestamp()
);
alter table tw_identity.workflow_frozen_absences enable row level security;
revoke all on tw_identity.workflow_frozen_absences from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_frozen_absence_immutable before update or delete on tw_identity.workflow_frozen_absences
 for each row execute function tw_identity.workflow_immutable_record();

-- A trusted worker supplies the current owner context. Lock in the same order
-- as retention commands and take the destination lock before checking quota.
create function tw_identity.workflow_frozen_target(p_deletion uuid,p_check uuid,p_reservation uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d tw_identity.workflow_owner_deletions%rowtype;v tw_identity.workflow_visits%rowtype;
 r tw_identity.workflow_attachment_reservations%rowtype;f tw_identity.workflow_verified_files%rowtype;
 item jsonb;actor_id uuid;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_frozen_cleanup_enabled and workflow_instances_enabled for share;
 if not found or not tw_identity.workflow_files_enabled() then raise exception 'Cleanup disabled' using errcode='42501';end if;
 select * into d from tw_identity.workflow_owner_deletions where id=p_deletion;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 actor_id:=tw_identity.workflow_retention_owner(d.org_id,d.group_id);
 if actor_id is distinct from d.requested_by then raise exception 'Owner changed' using errcode='42501';end if;
 select * into strict v from tw_identity.workflow_visits where id=d.visit_id for update;
 select * into r from tw_identity.workflow_attachment_reservations where id=p_reservation and visit_id=v.id;
 if not found or v.revision<>d.requested_revision+1 or exists(
  select 1 from tw_identity.workflow_file_retirements where reservation_id=p_reservation)
 then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 select * into f from tw_identity.workflow_verified_files where reservation_id=r.id;
 if not found then raise exception 'Unverified file' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id and org_id=r.org_id and group_id=r.group_id
  and enabled and verified_at is not null for update;
 if not found or tw_identity.runtime_destination_registered(r.destination_id) is distinct from true
  or tw_identity.physical_binding_matches(r.destination_id,r.binding_mode,r.binding_fingerprint) is distinct from true
 then raise exception 'Binding unavailable' using errcode='42501';end if;
 item:=tw_identity.workflow_retention_item(v);
 if p_check is null or (item->>'checkId')::uuid is distinct from p_check
  or item->'blockers' is distinct from '["deletion_pending"]'::jsonb
 then raise exception 'Fresh clearance required' using errcode='42501';end if;
 return jsonb_build_object('deletionId',d.id,'checkId',p_check,'reservationId',r.id,
  'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,
  'objectId',r.object_id,'generation',f.generation,'attemptId',f.attempt_id,'bytes',r.expected_bytes);
end $$;

-- Private attestation boundary. Only the verifier may call this after a
-- positive whole-object absence check. A changed review requires new proof.
create function tw_identity.workflow_settle_frozen_absence(p_target jsonb,p_lookup boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d tw_identity.workflow_owner_deletions%rowtype;rid uuid:=(p_target->>'reservationId')::uuid;
 cid uuid:=(p_target->>'checkId')::uuid;prior jsonb;actor_id uuid;sr int;ur int;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_frozen_cleanup_enabled for share;
 if not found or p_lookup is null then raise exception 'Cleanup disabled' using errcode='42501';end if;
 select * into d from tw_identity.workflow_owner_deletions where id=(p_target->>'deletionId')::uuid;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 actor_id:=tw_identity.workflow_retention_owner(d.org_id,d.group_id);
 if actor_id is distinct from d.requested_by then raise exception 'Owner changed' using errcode='42501';end if;
 perform 1 from tw_identity.workflow_visits where id=d.visit_id for update;
 select target into prior from tw_identity.workflow_frozen_absences where reservation_id=rid;
 if found then
  if prior is distinct from p_target then raise exception 'Receipt conflict' using errcode='40001';end if;
 else
  if tw_identity.workflow_frozen_target(d.id,cid,rid) is distinct from p_target
   then raise exception 'Target changed' using errcode='42501';end if;
  if p_lookup then return null;end if;
  select s.revision,u.revision into strict sr,ur from tw_identity.workflow_attachment_reservations r
   join tw_identity.workflow_step_instances s on s.id=r.step_instance_id
   join tw_identity.workflow_submission_units u on u.id=r.submission_id where r.id=rid;
  insert into tw_identity.workflow_frozen_absences(reservation_id,deletion_id,check_id,target) values(rid,d.id,cid,p_target);
  insert into tw_identity.workflow_file_retirements(reservation_id,kind,visit_revision,step_revision,submission_revision)
   values(rid,'owner_deletion',d.requested_revision+1,sr,ur);
  insert into tw_identity.workflow_file_releases(reservation_id,reason,visit_revision,step_revision,submission_revision)
   values(rid,'verified_absent',d.requested_revision+1,sr,ur);
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(actor_id,d.org_id,'workflow_frozen_charge_released',rid);
 end if;
 return jsonb_build_object('reservationId',rid,'deletionId',d.id,'checkId',cid,'state','released','bytes',p_target->'bytes');
end $$;
revoke all on function tw_identity.workflow_frozen_target(uuid,uuid,uuid),tw_identity.workflow_settle_frozen_absence(jsonb,boolean)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
