-- Private review after d2-output-recovery. No route or operational grant.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
lock table tw_identity.data_intake_gate,tw_identity.storage_removal_jobs_v3 in share row exclusive mode;
do $guard$
begin
 if session_user<>'postgres' or current_user<>'postgres'
 or not exists(select from tw_identity.data_intake_gate where singleton and not staff_output_transfers_enabled
  and not staff_output_cleanup_worker_enabled)
 or exists(select from tw_identity.storage_removal_jobs_v3 where state='spent')
 or not exists(select from pg_trigger where tgrelid='tw_identity.storage_removal_jobs_v3'::regclass
  and tgname='removal_history_v3' and tgfoid='tw_identity.guard_storage_removal_job_v3()'::regprocedure and tgenabled='O')
 or to_regprocedure('tw_identity.output_cleanup_dispatch_v4(uuid,text)') is null
 or to_regprocedure('tw_identity.active_output_owner_v4(tw_identity.storage_attempts_v2)') is null
 then raise exception 'Inactive renewal review required';end if;
end $guard$;

-- Append decisions to the metered job. The original approval, requester,
-- target and revision never change. The database issues each approval ID.
create type tw_identity.output_renewal_v4 as (
 approval_id uuid, prior_id uuid, request_key uuid, owner_id uuid,
 approved_at timestamptz, expires_at timestamptz
);
alter table tw_identity.storage_removal_jobs_v3
 add column output_renewals tw_identity.output_renewal_v4[],
 add constraint output_renewal_scope_v4 check(output_renewals is null or
  (output_reservation_id is not null and approved_at is not null
   and cardinality(output_renewals)>0 and array_lower(output_renewals,1)=1 and array_ndims(output_renewals)=1));

-- Permit a single append on an expired, undispatched staff job. A normal
-- transition cannot edit an earlier decision, even as it records a reply.
create or replace function tw_identity.guard_storage_removal_job_v3()
returns trigger language plpgsql security invoker set search_path='' as $$
declare prior tw_identity.output_renewal_v4;entry tw_identity.output_renewal_v4;
begin
 if tg_op='INSERT' then
  if new.output_renewals is not null then raise exception 'Initial renewal denied' using errcode='42501';end if;
  return new;
 end if;
 if tg_op<>'UPDATE' then raise exception 'Removal history immutable' using errcode='42501';end if;
 if new.output_renewals is distinct from old.output_renewals then
  prior:=old.output_renewals[cardinality(old.output_renewals)];
  entry:=new.output_renewals[cardinality(new.output_renewals)];
  if old.state='approved' and old.output_reservation_id is not null and old.dispatch_id is null
    and session_user='authenticator' and current_setting('role',true)='authenticated'
    and (to_jsonb(new)-'output_renewals')=(to_jsonb(old)-'output_renewals')
    and entry is not null and entry.owner_id=tw_identity.actor() and entry.owner_id<>old.requester_id
    and entry.prior_id=coalesce(prior.approval_id,old.job_id)
    and entry.approved_at>=coalesce(prior.expires_at,old.approval_expires_at)
    and entry.approved_at<=clock_timestamp() and entry.expires_at=entry.approved_at+interval '5 minutes'
    and entry.approval_id<>old.job_id
    and not exists(select from unnest(old.output_renewals) x where x.request_key=entry.request_key or x.approval_id=entry.approval_id)
    and new.output_renewals=array_append(old.output_renewals,entry)
  then return new;end if;
  raise exception 'Output renewal history immutable' using errcode='40001';
 end if;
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

create trigger removal_initial_renewal_v4 before insert on tw_identity.storage_removal_jobs_v3
 for each row execute function tw_identity.guard_storage_removal_job_v3();

create function tw_identity.review_output_renewal_v4(p_job uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a tw_identity.storage_attempts_v2%rowtype;j tw_identity.storage_removal_jobs_v3%rowtype;
 current_approval tw_identity.output_renewal_v4;actor uuid:=tw_identity.actor();expiry timestamptz;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or actor is null
 then raise exception 'Owner review required' using errcode='42501';end if;
 a:=tw_identity.lock_output_job_v4(p_job,'approved');
 if tw_identity.active_output_owner_v4(a) is distinct from actor
 then raise exception 'Independent owner authorization required' using errcode='42501';end if;
 select * into strict j from tw_identity.storage_removal_jobs_v3 where job_id=p_job;
 current_approval:=j.output_renewals[cardinality(j.output_renewals)];
 expiry:=coalesce(current_approval.expires_at,j.approval_expires_at);
 return jsonb_build_object('jobId',p_job,'submissionId',a.submission_id,'draftId',a.output_draft_id,
  'revision',j.request_revision,'reservationId',j.output_reservation_id,'slotId',a.slot_id,
  'bytes',a.expected_bytes,'mime',a.expected_mime,'approvalId',coalesce(current_approval.approval_id,j.job_id),
  'expiresAt',floor(extract(epoch from expiry)*1000)::bigint,'expired',expiry<=clock_timestamp());
end $$;

-- Re-read the locked scope, including live owner membership and author role.
-- A retry with the same request key can only return the original receipt.
create function tw_identity.renew_output_cleanup_v4(
 p_job uuid,p_res uuid,p_revision integer,p_prior uuid,p_key uuid,p_confirm boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
declare review jsonb;actor uuid:=tw_identity.actor();decision tw_identity.output_renewal_v4;stamp timestamptz;
begin
 if p_confirm is distinct from true or p_key is null or p_prior is null
 then raise exception 'Explicit output renewal required' using errcode='42501';end if;
 review:=tw_identity.review_output_renewal_v4(p_job);
 if (review->>'reservationId')::uuid is distinct from p_res or (review->>'revision')::integer is distinct from p_revision
 then raise exception 'Output renewal scope changed' using errcode='40001';end if;
 select x.* into decision from tw_identity.storage_removal_jobs_v3 j
 cross join lateral unnest(j.output_renewals) x where j.job_id=p_job and x.request_key=p_key;
 if found then
  if decision.prior_id<>p_prior or decision.owner_id<>actor or decision.approval_id<>(review->>'approvalId')::uuid
  then raise exception 'Output renewal replay conflict' using errcode='40001';end if;
 else
  if (review->>'approvalId')::uuid<>p_prior or (review->>'expired')::boolean is not true
  then raise exception 'Current expired approval required' using errcode='40001';end if;
  stamp:=clock_timestamp();
  decision:=row(gen_random_uuid(),p_prior,p_key,actor,stamp,stamp+interval '5 minutes');
  update tw_identity.storage_removal_jobs_v3 set output_renewals=array_append(output_renewals,decision)
  where job_id=p_job and state='approved' and dispatch_id is null and output_reservation_id=p_res and request_revision=p_revision;
  if not found then raise exception 'Output renewal conflict' using errcode='40001';end if;
  insert into tw_identity.audit(actor_id,org_id,event,target_id)
   select actor,org_id,'output_cleanup_renewed',p_job from tw_identity.storage_removal_jobs_v3 where job_id=p_job;
 end if;
 return jsonb_build_object('jobId',p_job,'approvalId',decision.approval_id,
   'expiresAt',floor(extract(epoch from decision.expires_at)*1000)::bigint);
end $$;

-- The original two-argument operation never gains authority from a renewal.
-- A delayed worker must present the exact, latest server-issued approval ID.
create function tw_identity.dispatch_output_cleanup_v4(p_job uuid,p_writer_ref text,p_renewal uuid)
returns jsonb language plpgsql set search_path='' as $$
declare a tw_identity.storage_attempts_v2%rowtype;j tw_identity.storage_removal_jobs_v3%rowtype;
 decision tw_identity.output_renewal_v4;owner_id uuid;expiry timestamptz;dispatch uuid:=gen_random_uuid();stamp timestamptz;
begin
 if session_user<>'postgres' or current_user<>'postgres' or p_writer_ref is null or p_writer_ref!~'^[A-Za-z0-9._:-]{1,160}$'
 then raise exception 'Removal administrator required' using errcode='42501';end if;
 a:=tw_identity.lock_output_job_v4(p_job,'approved');
 owner_id:=tw_identity.active_output_owner_v4(a);
 select * into strict j from tw_identity.storage_removal_jobs_v3 where job_id=p_job;
 decision:=j.output_renewals[cardinality(j.output_renewals)];
 expiry:=coalesce(decision.expires_at,j.approval_expires_at);
 stamp:=clock_timestamp();
 if p_renewal is distinct from decision.approval_id or owner_id is distinct from coalesce(decision.owner_id,j.approved_by)
    or stamp>=expiry or stamp<coalesce(decision.approved_at,j.approved_at)
 then raise exception 'Current output approval required' using errcode='42501';end if;
 update tw_identity.storage_removal_jobs_v3 set state='spent',dispatch_id=dispatch,
   writer_assurance_ref=p_writer_ref,spent_at=stamp
 where job_id=p_job and state='approved' and dispatch_id is null and expiry>clock_timestamp();
 if not found then raise exception 'Output dispatch conflict' using errcode='40001';end if;
 return jsonb_build_object('jobId',p_job,'dispatchId',dispatch,'attemptId',a.attempt_id,'destinationId',a.destination_id,
  'fingerprint',a.fingerprint,'mode',a.mode,'objectId',a.object_id,'generation',a.generation,
  'bytes',a.expected_bytes,'expiresAt',floor(extract(epoch from expiry)*1000)::bigint);
end $$;

create or replace function tw_identity.spend_output_cleanup_v4(p_job uuid,p_writer_ref text)
returns jsonb language sql set search_path='' as $$
 select tw_identity.dispatch_output_cleanup_v4(p_job,p_writer_ref,null)
$$;

revoke all on type tw_identity.output_renewal_v4 from public,anon,authenticated,service_role,authenticator,tw_attachment_service,tw_attachment_cleanup;
revoke all on function tw_identity.review_output_renewal_v4(uuid),
 tw_identity.renew_output_cleanup_v4(uuid,uuid,integer,uuid,uuid,boolean),
 tw_identity.dispatch_output_cleanup_v4(uuid,text,uuid)
 from public,anon,authenticated,service_role,authenticator,tw_attachment_service,tw_attachment_cleanup;
commit;
