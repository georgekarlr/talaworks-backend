-- Disposable review after private output cleanup and the closed user inspection functions.
-- No caller grants. Every outcome retains both charges and the original dispatch.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
set local search_path=pg_catalog;
lock table tw_identity.data_intake_gate,tw_identity.storage_recovery_jobs_v2,
 tw_attachment_http_private.user_storage_proof_key in share row exclusive mode;
do $guard$
declare f regprocedure:='public.tw_user_recovery_observe_v4(text,text)'::regprocedure;
 old_check text:=$old$provider!~'^[A-Za-z0-9._-]{1,512}$'$old$;
 new_check text:=$new$(length(provider) not between 1 and 512 or provider~'[^A-Za-z0-9._-]')$new$;
 definition text;
begin
 if current_user<>'postgres' or session_user<>'postgres'
 or not exists(select from tw_identity.data_intake_gate where singleton and not staff_output_transfers_enabled
  and not staff_output_cleanup_worker_enabled)
 or exists(select from tw_attachment_http_private.user_storage_proof_key)
 or exists(select from tw_identity.storage_recovery_jobs_v2)
 or tw_identity.output_history_guarded_v4() is distinct from true
 or not exists(select from pg_trigger where tgrelid='tw_identity.storage_recovery_jobs_v2'::regclass
   and tgname='storage_inspection_immutable_v2' and tgenabled='O'
   and tgfoid='tw_identity.storage_inspection_immutable_v2()'::regprocedure)
 then raise exception 'Inactive output inspection review required';end if;
 -- PostgreSQL rejects a repetition bound of 512. Change only this predicate
 -- on the closed 13D21C definition. Preserve its authorization and ACL.
 if not exists(select from pg_proc where oid=f and prosecdef and proowner='postgres'::regrole
   and md5(prosrc)='59d850895230814df90615b7c393aa2a')
 or exists(select from pg_roles where rolname in ('anon','authenticated','service_role','authenticator')
   and has_function_privilege(oid,f,'execute'))
 then raise exception 'Closed inspection baseline required';end if;
 definition:=pg_get_functiondef(f);
 if strpos(definition,old_check)=0 then raise exception 'Inspection predicate unavailable';end if;
 execute replace(definition,old_check,new_check);
end $guard$;

-- The manager supplies no provider identifiers. The database binds the
-- unresolved operation, original session and owner to a short-lived request.
create table tw_identity.output_inspection_requests_v4(
 id uuid primary key default gen_random_uuid(),
 reservation_id uuid not null references tw_identity.approval_output_reservations(id),
 revision integer not null check(revision>0),
 operation_id uuid not null references tw_identity.storage_dispatch_v2(operation_id),
 operator_id uuid not null references tw_identity.principals(id),
 operator_session uuid not null,
 owner_id uuid not null references tw_identity.principals(id),
 requested_at timestamptz not null default clock_timestamp(),
 check(owner_id<>operator_id)
);
create index output_inspection_by_operation_v4 on tw_identity.output_inspection_requests_v4(operation_id,requested_at);
alter table tw_identity.output_inspection_requests_v4 enable row level security;
revoke all on tw_identity.output_inspection_requests_v4 from public,anon,authenticated,authenticator,
 service_role,tw_attachment_service,tw_attachment_cleanup;
create trigger output_inspection_fixed_v4 before update or delete on tw_identity.output_inspection_requests_v4
 for each row execute function tw_identity.storage_deny_history_change_v2();
create trigger output_inspection_history_v4 before truncate on tw_identity.output_inspection_requests_v4
 for each statement execute function tw_identity.storage_deny_history_change_v2();

-- Shared by request, approval, opening, recording evidence and checking a lost reply.
create function tw_identity.output_inspection_target_v4(p_res uuid,p_revision integer,p_manager uuid,p_owner uuid)
returns tw_identity.storage_dispatch_v2 language plpgsql set search_path='' as $$
declare op tw_identity.storage_dispatch_v2%rowtype;d tw_identity.approval_output_drafts%rowtype;
 draft uuid;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or tw_identity.actor() is null or p_manager is null or p_owner is null or p_manager=p_owner
 or tw_identity.actor() not in (p_manager,p_owner) or tw_identity.output_history_guarded_v4() is distinct from true
 then raise exception 'Inspection access denied' using errcode='42501';end if;
 perform tw_identity.storage_lock_budget_v2();
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled
  and staff_output_cleanup_worker_enabled and staff_output_pages_enabled for share;
 if not found then raise exception 'Inspection inactive' using errcode='42501';end if;
 select draft_id into draft from tw_identity.approval_output_reservations where id=p_res;
 d:=tw_identity.lock_output_draft(draft);
 select x.* into op from tw_identity.approval_output_reservations r
 join tw_identity.data_submissions s on s.id=d.submission_id and s.revision=d.case_revision and s.status='submitted'
 join tw_identity.data_case_workflow w on w.submission_id=s.id and w.state='in_review' and w.decision is null
 join tw_identity.groups g on g.org_id=s.org_id and g.id=s.group_id and g.status='active'
 join tw_identity.memberships m on m.org_id=s.org_id and m.principal_id=p_manager and m.status='active'
 join tw_identity.storage_attempts_v2 a on a.output_reservation_id=r.id and a.attempt_id=r.attempt_id
 join tw_identity.storage_dispatch_v2 x on x.attempt_id=a.attempt_id and x.state in ('spent','unknown')
 join tw_identity.approval_output_reservations orig on orig.id=r.replaces_id and orig.draft_id=r.draft_id
  and orig.slot_id=r.slot_id and orig.destination_id=r.destination_id
 where r.id=p_res and r.draft_id=d.id and d.revision=p_revision and r.replaces_revision=p_revision
  and r.claim_revision=p_revision and r.released_at is null and r.cleanup_key is null
  and r.generation is null and r.committed_at is null and orig.cleanup_key is null
  and orig.released_at is null and orig.committed_at is not null
  and p_manager not in (d.author_id,s.applicant_id)
  and tw_identity.data_staff_role(s.org_id,s.group_id,p_manager) in ('Owner','Manager')
  and tw_identity.output_cleanup_owner_v4(s.org_id,s.applicant_id,d.author_id)=p_owner
  and (select count(*) from tw_identity.principals where id in (p_manager,p_owner) and state='active')=2
  and not exists(select from tw_attachment_http_private.registry where subject in (p_manager,p_owner))
  and a.phase in ('executing','uncertain') and a.published_at is null and a.generation is null and a.cleaned_at is null
  and a.actor_id=d.author_id and a.case_revision=d.case_revision and a.draft_revision=p_revision
  and a.submission_id=s.id and a.output_draft_id=d.id
  and (a.slot_id,a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
    =(r.slot_id,r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
  and tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint)
  and not exists(select from tw_identity.multipart_upload_sessions where output_reservation_id=r.id or object_id=r.object_id)
  for update of r,a,x,orig;
 if not found then raise exception 'Inspection target unavailable' using errcode='42501';end if;
 return op;
end $$;

create function tw_identity.request_output_inspection_v4(p_res uuid,p_revision integer,p_confirm boolean)
returns uuid language plpgsql security definer set search_path='' as $$
declare manager uuid:=tw_identity.actor();sid uuid:=(auth.jwt()->>'session_id')::uuid;owner uuid;
 op tw_identity.storage_dispatch_v2%rowtype;q tw_identity.output_inspection_requests_v4%rowtype;
begin
 if p_confirm is distinct from true or sid is null then raise exception 'Manager confirmation required' using errcode='42501';end if;
 select o.owner_id into owner from tw_identity.approval_output_reservations r
 join tw_identity.approval_output_drafts d on d.id=r.draft_id
 join tw_identity.data_submissions s on s.id=d.submission_id join tw_identity.organizations o on o.id=s.org_id where r.id=p_res;
 op:=tw_identity.output_inspection_target_v4(p_res,p_revision,manager,owner);
 select * into q from tw_identity.output_inspection_requests_v4 where operation_id=op.operation_id
 and requested_at>clock_timestamp()-interval '5 minutes' order by requested_at desc limit 1;
 if found then
  if (q.operator_id,q.operator_session,q.owner_id)=(manager,sid,owner) then return q.id;end if;
  raise exception 'Inspection request pending' using errcode='40001';
 end if;
 if exists(select from tw_identity.storage_recovery_jobs_v2 where attempt_id=op.attempt_id)
 or exists(select from tw_identity.storage_attempts_v2 where attempt_id=op.attempt_id and recovery_frozen_at is not null)
 then raise exception 'Inspection already assigned' using errcode='40001';end if;
 insert into tw_identity.output_inspection_requests_v4(reservation_id,revision,operation_id,operator_id,operator_session,owner_id)
 values(p_res,p_revision,op.operation_id,manager,sid,owner) returning * into strict q;
 return q.id;
end $$;

create function tw_identity.approve_output_inspection_v4(p_job uuid,p_res uuid,p_revision integer,p_confirm boolean)
returns uuid language plpgsql security definer set search_path='' as $$
declare q tw_identity.output_inspection_requests_v4%rowtype;op tw_identity.storage_dispatch_v2%rowtype;
begin
 select * into q from tw_identity.output_inspection_requests_v4 where id=p_job and reservation_id=p_res
  and revision=p_revision and owner_id=tw_identity.actor();
 if not found or p_confirm is distinct from true then raise exception 'Independent owner required' using errcode='42501';end if;
 op:=tw_identity.output_inspection_target_v4(p_res,p_revision,q.operator_id,q.owner_id);
 if op.operation_id<>q.operation_id or q.requested_at<=clock_timestamp()-interval '5 minutes'
 then raise exception 'Inspection request expired' using errcode='40001';end if;
 if exists(select from tw_identity.storage_recovery_jobs_v2 where job_id=q.id and operation_id=op.operation_id
   and attempt_id=op.attempt_id and approved_by=q.owner_id and operator_id=q.operator_id and operator_session=q.operator_session)
 then return q.id;end if;
 insert into tw_identity.storage_recovery_jobs_v2(job_id,attempt_id,operation_id,operator_id,operator_session,
  approved_by,destination_id,fingerprint,expires_at)
 select q.id,a.attempt_id,q.operation_id,q.operator_id,q.operator_session,q.owner_id,a.destination_id,a.fingerprint,
  clock_timestamp()+interval '5 minutes' from tw_identity.storage_attempts_v2 a
 where a.attempt_id=op.attempt_id and a.recovery_frozen_at is null;
 if not found then raise exception 'Inspection unavailable' using errcode='40001';end if;
 return q.id;
end $$;

-- Only jobs originating from the replacement request participate. Existing
-- applicant and non-replacement jobs retain their own authorization rules.
create function tw_identity.guard_output_inspection_v4()
returns trigger language plpgsql security definer set search_path='' as $$
declare q tw_identity.output_inspection_requests_v4%rowtype;op tw_identity.storage_dispatch_v2%rowtype;
begin
 select * into q from tw_identity.output_inspection_requests_v4 where id=new.job_id;
 if not found then return new;end if;
 if tw_identity.actor() is distinct from q.operator_id or auth.jwt()->>'session_id' is distinct from q.operator_session::text
  or (new.operator_id,new.operator_session,new.approved_by,new.operation_id)
   is distinct from (q.operator_id,q.operator_session,q.owner_id,q.operation_id)
 then raise exception 'Inspection operator mismatch' using errcode='42501';end if;
 op:=tw_identity.output_inspection_target_v4(q.reservation_id,q.revision,q.operator_id,q.owner_id);
 if op.operation_id<>q.operation_id or op.attempt_id<>new.attempt_id
 then raise exception 'Inspection operation mismatch' using errcode='40001';end if;
 return new;
end $$;
create trigger output_inspection_scope_v4 before update on tw_identity.storage_recovery_jobs_v2
 for each row execute function tw_identity.guard_output_inspection_v4();

-- Read the durable result after a lost response. Never reopen or redispatch.
create function tw_identity.output_inspection_status_v4(p_job uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare q tw_identity.output_inspection_requests_v4%rowtype;op tw_identity.storage_dispatch_v2%rowtype;
 j tw_identity.storage_recovery_jobs_v2%rowtype;
begin
 select * into q from tw_identity.output_inspection_requests_v4 where id=p_job
  and operator_id=tw_identity.actor() and operator_session::text=auth.jwt()->>'session_id';
 if not found then raise exception 'Inspection access denied' using errcode='42501';end if;
 op:=tw_identity.output_inspection_target_v4(q.reservation_id,q.revision,q.operator_id,q.owner_id);
 if op.operation_id<>q.operation_id then raise exception 'Inspection operation mismatch' using errcode='40001';end if;
 select * into j from tw_identity.storage_recovery_jobs_v2 where job_id=q.id
  and operation_id=op.operation_id and attempt_id=op.attempt_id;
 return jsonb_build_object('jobId',q.id,'status',case
  when j.job_id is null then case when q.requested_at<=clock_timestamp()-interval '5 minutes'
    then 'expired-held' else 'requested' end
  when j.completed_at is not null then 'observed-held'
  when j.expires_at<=clock_timestamp() then 'expired-held'
  when j.opened_at is not null then 'opened-held' else 'approved' end);
end $$;

revoke all on function tw_identity.output_inspection_target_v4(uuid,integer,uuid,uuid),
 tw_identity.request_output_inspection_v4(uuid,integer,boolean),
 tw_identity.approve_output_inspection_v4(uuid,uuid,integer,boolean),
 tw_identity.guard_output_inspection_v4(),tw_identity.output_inspection_status_v4(uuid)
 from public,anon,authenticated,service_role,authenticator,tw_attachment_service,tw_attachment_cleanup;
commit;
