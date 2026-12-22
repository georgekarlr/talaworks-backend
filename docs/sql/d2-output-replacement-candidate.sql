-- Review in a disposable database only. No new service grant or route.
-- A replacement consumes real storage for both objects. Only the slot
-- quantity calculation can credit the exact original, never the byte ledger.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

-- The ordinary entry must already exist with its private ACL. Never
-- create a public fallback if a prerequisite migration was skipped.
do $guard$
begin
 if to_regprocedure('tw_identity.reserve_output_attachment(uuid,integer,uuid,uuid,bigint,text,text)') is null
  or to_regclass('tw_identity.storage_attempts_v2') is null
  or to_regclass('tw_identity.multipart_upload_sessions') is null
  or not exists(select 1 from pg_trigger where tgrelid='tw_identity.approval_output_reservations'::regclass
   and tgname='storage_retain_output_charge_v2' and tgenabled='O')
 then raise exception 'Output replacement prerequisites missing';end if;
 if exists(select 1 from tw_identity.data_intake_gate where staff_output_transfers_enabled)
 then raise exception 'Disable staff transfers before staging';end if;
end $guard$;

alter table tw_identity.approval_output_reservations
 add column replaces_id uuid references tw_identity.approval_output_reservations(id),
 add column replaces_revision integer,
 add constraint output_replacement_shape check (
   (replaces_id is null and replaces_revision is null) or
   (replaces_id is not null and replaces_id<>id and replaces_revision is not null
    and replaces_revision>0 and (claim_revision is null or claim_revision=replaces_revision))
 );
create unique index output_one_active_replacement
 on tw_identity.approval_output_reservations(replaces_id)
 where replaces_id is not null and released_at is null;

-- Called under the existing case and draft locks. Check the same original
-- on admission, claim and commit, including after a retry or a role change.
create function tw_identity.lock_output_original(
 p_draft uuid,p_slot uuid,p_destination uuid,p_original uuid
) returns void language plpgsql security definer set search_path='' as $$
declare original_object uuid;
begin
 perform 1 from tw_identity.data_intake_gate
 where singleton and attachment_cleanup_enabled and staff_output_cleanup_worker_enabled
 and staff_output_transfers_enabled and staff_output_pages_enabled for share;
 if not found then raise exception 'Output replacement unavailable' using errcode='42501';end if;
 select object_id into original_object from tw_identity.approval_output_reservations
 where id=p_original and draft_id=p_draft and slot_id=p_slot and destination_id=p_destination
 and released_at is null and cleanup_key is null and committed_at is not null
 and attachment_id is not null and attempt_id is not null and generation is not null for update;
 if not found then raise exception 'Output original unavailable' using errcode='40001';end if;
 -- The v3 finalizer only authorizes applicant removal. An attempted staff
 -- original would retain its charge and block approval indefinitely.
 -- Multipart originals require their separate committed-cleanup worker.
 if exists(select 1 from tw_identity.storage_attempts_v2
           where output_reservation_id=p_original or object_id=original_object)
    or exists(select 1 from tw_identity.multipart_upload_sessions where output_reservation_id=p_original)
 then raise exception 'Output cleanup path unavailable' using errcode='42501';end if;
end $$;

create function tw_identity.reserve_output_change(
 p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,
 p_mime text,p_sha256 text,p_original uuid
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 d tw_identity.approval_output_drafts%rowtype;
 v tw_identity.approval_output_rule_versions%rowtype;
 dst tw_identity.attachment_destinations%rowtype;
 r tw_identity.approval_output_reservations%rowtype;
 slot jsonb;
begin
 if p_slot is null or p_key is null or p_bytes is null or p_bytes not between 1 and 10485760
    or p_mime is null or p_sha256 is null or p_sha256 !~ '^[a-f0-9]{64}$'
 then raise exception 'Invalid output reservation' using errcode='22023';end if;
 d:=tw_identity.output_draft_context(p_draft,p_revision);
 select v0.* into strict v from tw_identity.approval_output_rule_versions v0
 join tw_identity.data_submissions s on s.org_id=v0.org_id and s.group_id=v0.group_id
 and s.rule_version=v0.rule_version where s.id=d.submission_id;
 select f into slot from jsonb_array_elements(v.slots) f where (f->>'slotId')::uuid=p_slot;
 if not found or p_bytes>coalesce((slot->>'maxBytes')::bigint,10485760)
    or (slot->'allowedMimeTypes' ? p_mime) is not true
 then raise exception 'Slot constraints' using errcode='22023';end if;
 if p_original is not null then
  perform tw_identity.lock_output_original(d.id,p_slot,v.destination_id,p_original);
 end if;
 select * into dst from tw_identity.attachment_destinations
 where id=v.destination_id and org_id=v.org_id and group_id=v.group_id for update;
 if not found or tw_identity.configured_destination_accepts_new_files(dst.id) is not true
 then raise exception 'Output destination unavailable' using errcode='42501';end if;
 select * into r from tw_identity.approval_output_reservations where draft_id=d.id and request_key=p_key;
 if found then
  if r.released_at is not null or r.attempt_id is not null or r.expires_at<=clock_timestamp()
   or r.slot_id<>p_slot or r.expected_bytes<>p_bytes or r.expected_mime<>p_mime or r.expected_sha256<>p_sha256
   or r.replaces_id is distinct from p_original or (p_original is not null and r.replaces_revision<>p_revision)
  then raise exception 'Output reservation conflict' using errcode='40001';end if;
 else
  -- An ordinary upload in a different slot could advance the draft and
  -- invalidate the pending replacement before its verified commit.
  if exists(select 1 from tw_identity.approval_output_reservations
    where draft_id=d.id and released_at is null and (committed_at is null or cleanup_key is not null)
      and (p_original is not null or replaces_id is not null))
  then raise exception 'Output replacement pending' using errcode='40001';end if;
  if (select count(*) from tw_identity.approval_output_reservations
      where draft_id=d.id and slot_id=p_slot and released_at is null and id is distinct from p_original)
      >=coalesce((slot->>'maxFiles')::bigint,9223372036854775807::bigint)
     or tw_identity.destination_charged_bytes(dst.id)+p_bytes>dst.quota_bytes
  then raise exception 'Output capacity exceeded' using errcode='40001';end if;
  insert into tw_identity.approval_output_reservations(
   draft_id,destination_id,slot_id,request_key,expected_bytes,expected_mime,expected_sha256,expires_at,
   replaces_id,replaces_revision)
  values(d.id,dst.id,p_slot,p_key,p_bytes,p_mime,p_sha256,clock_timestamp()+interval '5 minutes',
   p_original,case when p_original is not null then d.revision end) returning * into r;
 end if;
 return jsonb_build_object('reservationId',r.id,'draftId',d.id,'submissionId',d.submission_id,
  'slotId',r.slot_id,'bytes',r.expected_bytes,'mime',r.expected_mime,
  'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint);
end $$;

-- Preserve ordinary reserve callers and their exact receipt shape. They
-- cannot recover a replacement using its idempotency key or vice versa.
create or replace function tw_identity.reserve_output_attachment(
 p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text
) returns jsonb language sql security definer set search_path='' as $$
 select tw_identity.reserve_output_change(p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256,null)
$$;

create function tw_identity.reserve_output_replacement(
 p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_original uuid,
 p_key uuid,p_bytes bigint,p_mime text,p_sha256 text
) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_staff_output_transfer();
 perform tw_identity.require_output_draft_scope(p_submission,p_draft);
 if p_original is null then raise exception 'Original required' using errcode='22023';end if;
 return tw_identity.reserve_output_change(p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256,p_original);
end $$;

-- Both verified publication paths transition committed_at once. The parent
-- command owns the single revision increment. A failure here rolls back the
-- whole statement, including the publication and any original cleanup mark.
create function tw_identity.guard_output_replacement()
returns trigger language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;
begin
 if (new.replaces_id,new.replaces_revision) is distinct from (old.replaces_id,old.replaces_revision)
 then raise exception 'Output replacement is immutable' using errcode='42501';end if;
 if new.replaces_id is null or not (
   (old.attempt_id is null and new.attempt_id is not null) or
   (old.committed_at is null and new.committed_at is not null)
 ) then return new;end if;
 d:=tw_identity.output_draft_context(new.draft_id,new.replaces_revision);
 if new.claim_revision is distinct from d.revision or new.released_at is not null
    or new.cleanup_key is not null or new.expires_at<=clock_timestamp()
 then raise exception 'Output replacement changed' using errcode='40001';end if;
 perform tw_identity.lock_output_original(d.id,new.slot_id,new.destination_id,new.replaces_id);
 if new.committed_at is not null then
  perform tw_identity.mark_output_for_cleanup(d.id,new.replaces_id);
  if not exists(select 1 from tw_identity.approval_output_reservations
    where id=new.replaces_id and cleanup_key is not null and released_at is null)
  then raise exception 'Original cleanup not scheduled' using errcode='40001';end if;
 end if;
 return new;
end $$;

create trigger output_replacement_transition before update
 on tw_identity.approval_output_reservations for each row
 when (old.replaces_id is not null or new.replaces_id is not null)
 execute function tw_identity.guard_output_replacement();

revoke all on function tw_identity.lock_output_original(uuid,uuid,uuid,uuid),
 tw_identity.reserve_output_change(uuid,integer,uuid,uuid,bigint,text,text,uuid),
 tw_identity.reserve_output_replacement(uuid,uuid,integer,uuid,uuid,uuid,bigint,text,text),
 tw_identity.guard_output_replacement()
 from public,anon,authenticated,service_role,tw_attachment_service,tw_attachment_cleanup;
commit;
