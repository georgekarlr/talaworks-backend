-- Private disposable review after d2-output-cleanup. No operational grants.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
lock table tw_identity.data_intake_gate,tw_identity.storage_removal_jobs_v3 in share row exclusive mode;
do $guard$
begin
 if session_user<>'postgres' or current_user<>'postgres'
 or not exists(select from tw_identity.data_intake_gate where singleton and not staff_output_transfers_enabled
  and not staff_output_cleanup_worker_enabled)
 or exists(select from tw_identity.storage_removal_jobs_v3 where state in ('requested','approved','spent'))
 or not exists(select from pg_trigger where tgrelid='tw_identity.storage_removal_jobs_v3'::regclass
  and tgname='removal_history_v3' and tgfoid='tw_identity.guard_storage_removal_job_v3()'::regprocedure and tgenabled='O')
 or not exists(select from pg_trigger where tgrelid='tw_identity.storage_removal_jobs_v3'::regclass
  and tgname='freeze_output_target_v4' and tgenabled='O')
 then raise exception 'Inactive output recovery review required';end if;
end $guard$;

-- An exact delete reply and a subsequent inventory check are separate facts.
-- Existing rows have no checkpoint. Never backfill a receipt from a listing.
alter table tw_identity.storage_removal_jobs_v3 add column output_acknowledged_at timestamptz,
 add constraint output_ack_scope_v4 check(output_acknowledged_at is null or
  (output_reservation_id is not null and state in ('spent','observed') and spent_at is not null
   and output_acknowledged_at>=spent_at and (observed_at is null or observed_at>=output_acknowledged_at)));

-- Permit exactly one additional transition, recording an acknowledgment
-- on a spent staff dispatch without changing any other field.
create or replace function tw_identity.guard_storage_removal_job_v3()
returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if tg_op<>'UPDATE' then raise exception 'Removal history immutable' using errcode='42501';end if;
 if new.output_acknowledged_at is distinct from old.output_acknowledged_at then
  if session_user='postgres' and current_user='postgres' and old.state='spent'
   and old.output_reservation_id is not null and old.output_acknowledged_at is null
   and new.output_acknowledged_at is not null
   and (to_jsonb(new)-'output_acknowledged_at')=(to_jsonb(old)-'output_acknowledged_at')
  then return new;end if;
  raise exception 'Output acknowledgment immutable' using errcode='40001';
 end if;
 if (new.job_id,new.attempt_id,new.reservation_id,new.org_id,new.requester_id,new.request_revision,new.requested_at)
 is distinct from (old.job_id,old.attempt_id,old.reservation_id,old.org_id,old.requester_id,old.request_revision,old.requested_at)
 or not ((old.state='requested' and new.state='approved') or (old.state='approved' and new.state='spent')
      or (old.state='spent' and new.state in ('unknown','observed')))
 or (old.approved_at is not null and (new.approved_by,new.approved_at,new.approval_expires_at)
     is distinct from (old.approved_by,old.approved_at,old.approval_expires_at))
 or (old.spent_at is not null and (new.dispatch_id,new.spent_at,new.writer_assurance_ref)
     is distinct from (old.dispatch_id,old.spent_at,old.writer_assurance_ref))
 then raise exception 'Removal transition denied' using errcode='40001';end if;
 return new;
end $$;

-- A trusted operator calls this only after the exact version adapter
-- validated both the pre-delete inventory and the provider's reply.
create function tw_identity.acknowledge_output_deletion_v4(
 p_job uuid,p_dispatch uuid,p_attempt uuid,p_destination uuid,p_fingerprint text,
 p_object uuid,p_generation text,p_bytes bigint
) returns void language plpgsql set search_path='' as $$
declare j tw_identity.storage_removal_jobs_v3%rowtype;
begin
 if session_user<>'postgres' or current_user<>'postgres' or p_dispatch is null
 then raise exception 'Removal administrator required' using errcode='42501';end if;
 perform tw_identity.storage_lock_budget_v2();
 select * into strict j from tw_identity.storage_removal_jobs_v3
 where job_id=p_job and output_reservation_id is not null and dispatch_id=p_dispatch for update;
 if j.state not in ('spent','observed') or j.attempt_id is distinct from p_attempt
 or not exists(select from tw_identity.storage_attempts_v2 a join tw_identity.approval_output_reservations r
    on r.id=a.output_reservation_id and r.attempt_id=a.attempt_id
    where a.attempt_id=j.attempt_id and r.id=j.output_reservation_id and r.cleanup_key=j.job_id
    and tw_identity.output_dispatch_complete_v4(a) and a.phase='stored' and a.published_at is not null
    and (a.destination_id,a.fingerprint,a.object_id,a.generation,a.expected_bytes)
       =(p_destination,p_fingerprint,p_object,p_generation,p_bytes))
 then raise exception 'Output acknowledgment mismatch' using errcode='40001';end if;
 if j.output_acknowledged_at is not null then return;end if;
 update tw_identity.storage_removal_jobs_v3 set output_acknowledged_at=clock_timestamp()
 where job_id=p_job and state='spent' and output_acknowledged_at is null;
 if not found then raise exception 'Output acknowledgment unavailable' using errcode='40001';end if;
end $$;

-- Resolve an interrupted dispatch from the original private job reference.
-- No storage identifiers or new authority to delete are returned here.
create function tw_identity.output_cleanup_dispatch_v4(p_job uuid,p_writer_ref text)
returns uuid language plpgsql stable set search_path='' as $$
declare result uuid;
begin
 if session_user<>'postgres' or current_user<>'postgres'
 then raise exception 'Removal administrator required' using errcode='42501';end if;
 select dispatch_id into strict result from tw_identity.storage_removal_jobs_v3
 where job_id=p_job and output_reservation_id is not null and writer_assurance_ref=p_writer_ref
 and dispatch_id is not null and state in ('spent','unknown','observed');
 return result;
end $$;

-- Only the private inventory adapter consumes this projection. No deletion
-- expiry is provided, so this is not a valid input to the deletion adapter.
create function tw_identity.inspect_output_cleanup_v4(p_job uuid,p_dispatch uuid,p_writer_ref text)
returns jsonb language plpgsql set search_path='' as $$
declare j tw_identity.storage_removal_jobs_v3%rowtype;a tw_identity.storage_attempts_v2%rowtype;
begin
 if session_user<>'postgres' or current_user<>'postgres'
 then raise exception 'Removal administrator required' using errcode='42501';end if;
 perform tw_identity.storage_lock_budget_v2();
 if tw_identity.output_cleanup_dispatch_v4(p_job,p_writer_ref) is distinct from p_dispatch
 then raise exception 'Output dispatch mismatch' using errcode='42501';end if;
 select * into strict j from tw_identity.storage_removal_jobs_v3 where job_id=p_job;
 if j.state='observed' then
  -- The existing idempotent receipt path verifies the released reservation
  -- and immutable attempt. A completed job requires no provider traffic.
  perform tw_identity.record_output_cleanup_v4(p_job,p_dispatch,j.observation_digest,true);
  return jsonb_build_object('jobId',p_job,'dispatchId',p_dispatch,'state','released');
 end if;
 if not exists(select from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled
  and staff_output_cleanup_worker_enabled)
 then raise exception 'Output inspection unavailable' using errcode='42501';end if;
 a:=tw_identity.authorized_output_job_v4(p_job,j.state);
 return jsonb_build_object('jobId',p_job,'dispatchId',p_dispatch,'attemptId',a.attempt_id,
  'acknowledgedAt',j.output_acknowledged_at,
  'state',case when j.state='spent' and j.output_acknowledged_at is not null then 'acknowledged' else 'unconfirmed' end,
  'destinationId',a.destination_id,'fingerprint',a.fingerprint,'mode',a.mode,'objectId',a.object_id,
  'generation',a.generation,'bytes',a.expected_bytes,
  'inspectUntil',floor(extract(epoch from clock_timestamp())*1000)::bigint+60000);
end $$;

-- A digest only correlates trusted evidence. The operator must independently
-- confirm writer exclusion is still in force before inspecting and settling.
create function tw_identity.finish_output_recheck_v4(
 p_job uuid,p_dispatch uuid,p_writer_ref text,p_acknowledged_at timestamptz,p_inspect_until bigint,p_digest text
) returns void language plpgsql set search_path='' as $$
declare j tw_identity.storage_removal_jobs_v3%rowtype;now_ms bigint;
begin
 if session_user<>'postgres' or current_user<>'postgres' or p_dispatch is null
 then raise exception 'Removal administrator required' using errcode='42501';end if;
 perform tw_identity.storage_lock_budget_v2();
 select * into strict j from tw_identity.storage_removal_jobs_v3
 where job_id=p_job and dispatch_id=p_dispatch and output_reservation_id is not null
 and writer_assurance_ref=p_writer_ref and output_acknowledged_at=p_acknowledged_at and state in ('spent','observed');
 -- Recheck the live scope before evaluating the deadline. Lock waits must
 -- not allow a previously valid observation to settle after it expires.
 if j.state='spent' then
  perform tw_identity.authorized_output_job_v4(p_job,'spent');
  perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled
   and staff_output_cleanup_worker_enabled for share;
  if not found then raise exception 'Output inspection unavailable' using errcode='42501';end if;
 end if;
 now_ms:=floor(extract(epoch from clock_timestamp())*1000)::bigint;
 if j.state='spent' and (p_inspect_until is null or p_inspect_until<=now_ms or p_inspect_until>now_ms+60000
    or p_inspect_until-60000<floor(extract(epoch from j.output_acknowledged_at)*1000)::bigint)
 then raise exception 'Output inspection expired' using errcode='40001';end if;
 perform tw_identity.record_output_cleanup_v4(p_job,p_dispatch,p_digest,true);
end $$;

revoke all on function tw_identity.acknowledge_output_deletion_v4(uuid,uuid,uuid,uuid,text,uuid,text,bigint),
 tw_identity.output_cleanup_dispatch_v4(uuid,text),tw_identity.inspect_output_cleanup_v4(uuid,uuid,text),
 tw_identity.finish_output_recheck_v4(uuid,uuid,text,timestamptz,bigint,text)
 from public,anon,authenticated,service_role,authenticator,tw_attachment_service,tw_attachment_cleanup;
commit;
