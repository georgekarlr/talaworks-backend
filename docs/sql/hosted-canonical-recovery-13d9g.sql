-- 13D9G: inert private cleanup and reconciliation extension.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9G draft: requires reviewed operator issuance, independent evidence, writer cutover and cleanup ACLs';
end $interlock$;
alter table tw_identity.storage_attempts_v2
 add column recovery_frozen_at timestamptz,
 add column cleaned_at timestamptz,
 add constraint storage_cleaned_v2 check(cleaned_at is null or
 (phase='stored' and recovery_frozen_at is not null and cleaned_at>=recovery_frozen_at));
create or replace function tw_identity.storage_check_budget_v2(p_destination uuid,p_new_bytes bigint,p_new_count integer)
 returns void language plpgsql security invoker set search_path='' as $f$
declare g tw_identity.storage_attempt_budget_v2%rowtype;
 d tw_identity.storage_destination_budget_v2%rowtype;
 q bigint; n bigint; total numeric; dn bigint; dt numeric; charged numeric;
begin
 if p_new_bytes is null or p_new_count is null or
  not ((p_new_count=0 and p_new_bytes=0) or (p_new_count=1 and p_new_bytes between 1 and 10485760)) then
  raise exception 'Invalid storage admission' using errcode='22023';
 end if;
 select * into strict g from tw_identity.storage_attempt_budget_v2 where singleton for update;
 select quota_bytes into strict q from tw_identity.attachment_destinations
 where id=p_destination and enabled and verified_at is not null for update;
 select * into strict d from tw_identity.storage_destination_budget_v2 where destination_id=p_destination for update;
 charged:=tw_identity.destination_charged_bytes(p_destination);
 if charged is null or charged<0 or charged>q then raise exception 'Storage capacity exceeded' using errcode='40001';end if;
 select count(*),coalesce(sum(expected_bytes),0) into n,total from tw_identity.storage_attempts_v2 where published_at is null and cleaned_at is null;
 select count(*),coalesce(sum(expected_bytes),0) into dn,dt from tw_identity.storage_attempts_v2 where destination_id=p_destination and published_at is null and cleaned_at is null;
 if n+p_new_count>g.max_held_attempts or total+p_new_bytes>g.max_held_bytes
 or dn+p_new_count>d.max_held_attempts or dt+p_new_bytes>d.max_held_bytes then
  raise exception 'Storage admission capacity exceeded' using errcode='40001';
 end if;
end $f$;




-- Permanent freeze. Ordinary in-flight observations may lose their
-- acknowledgment after freeze; the separate positive-evidence archive
-- is the only subsequent observation path. No unfreeze/republication.
create function tw_identity.storage_freeze_dispatch_v2() returns trigger
language plpgsql security invoker set search_path='' as $f$
begin
 if exists(select 1 from tw_identity.storage_attempts_v2 where attempt_id=new.attempt_id and recovery_frozen_at is not null)
 then raise exception 'Attempt frozen' using errcode='40001';end if;
 return new;
end $f$;
create trigger storage_freeze_dispatch_v2 before insert or update on tw_identity.storage_dispatch_v2
 for each row execute function tw_identity.storage_freeze_dispatch_v2();
create function tw_identity.storage_freeze_attempt_v2() returns trigger
language plpgsql security invoker set search_path='' as $f$
begin
 if old.recovery_frozen_at is not null and
 (new.recovery_frozen_at is distinct from old.recovery_frozen_at or
 (to_jsonb(new)-'cleaned_at') is distinct from (to_jsonb(old)-'cleaned_at') or
 old.cleaned_at is not null and new.cleaned_at is distinct from old.cleaned_at)
 then raise exception 'Attempt frozen' using errcode='40001';end if;
 return new;
end $f$;
create trigger storage_freeze_attempt_v2 before update on tw_identity.storage_attempts_v2
 for each row execute function tw_identity.storage_freeze_attempt_v2();

-- Offline approved jobs only; no issuance endpoint, no seed, no deletion.
-- One job per attempt, even after failure or expiry. Future reviewed
-- interrupted-job reconciliation must not reset a spent deletion.
create table tw_identity.storage_recovery_jobs_v2 (
 job_id uuid primary key,
 attempt_id uuid not null unique references tw_identity.storage_attempts_v2(attempt_id),
 action text not null check(action in ('inspect','delete')),
 operation_id uuid references tw_identity.storage_dispatch_v2(operation_id),
 operator_id uuid not null references tw_identity.principals(id),
 operator_session uuid not null,
 approved_by uuid not null references tw_identity.principals(id),
 destination_id uuid not null references tw_identity.attachment_destinations(id),
 fingerprint text not null check(fingerprint ~ '^[0-9a-f]{64}$'),
 expires_at timestamptz not null,
 assertion_id uuid unique,
 opened_at timestamptz,
 cleanup_key uuid,
 terminal_digest text check(terminal_digest ~ '^[0-9a-f]{64}$'),
 terminal_expires_at timestamptz,
 deletion_spent_at timestamptz,
 evidence jsonb,
 completed_at timestamptz,
 check(approved_by<>operator_id),
 check((action='inspect' and operation_id is not null and cleanup_key is null and deletion_spent_at is null)
 or (action='delete' and operation_id is null)),
 check((assertion_id is null)=(opened_at is null)),
 check((deletion_spent_at is null and terminal_digest is null and terminal_expires_at is null)
 or (action='delete' and deletion_spent_at is not null and terminal_digest is not null and terminal_expires_at>deletion_spent_at)),
 check((evidence is null)=(completed_at is null)),
 check(completed_at is null or opened_at is not null and completed_at>=opened_at and jsonb_typeof(evidence)='object')
);
alter table tw_identity.storage_recovery_jobs_v2 enable row level security;
-- Internal context, all arguments from private verified operator path.
-- Live operator role/approval validation must also be enforced by host;
-- presence of an Auth session alone is not operator authorization.
create function tw_identity.storage_recovery_job_v2(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,p_open boolean)
 returns tw_identity.storage_recovery_jobs_v2 language plpgsql security invoker set search_path='' as $f$
declare j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict j from tw_identity.storage_recovery_jobs_v2 where job_id=p_job for update;
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=j.attempt_id for update;
 if p_operator is distinct from j.operator_id or p_session is distinct from j.operator_session or p_assertion is null
 or j.expires_at<=clock_timestamp() or j.completed_at is not null or a.cleaned_at is not null
 or (j.destination_id,j.fingerprint) is distinct from (a.destination_id,a.fingerprint)
 or not exists(select 1 from jsonb_array_elements(p_manifest) x where x->>'destinationId'=a.destination_id::text
 and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or not exists(select 1 from tw_identity.principals where id=j.operator_id and state='active')
 or not exists(select 1 from tw_identity.principals where id=j.approved_by and state='active')
 or not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id where u.id=j.operator_id and s.id=j.operator_session
 and u.deleted_at is null and u.email_confirmed_at is not null and not u.is_anonymous
 and (u.banned_until is null or u.banned_until<clock_timestamp()) and (s.not_after is null or s.not_after>clock_timestamp()))
 then raise exception 'Recovery denied' using errcode='42501';end if;
 if p_open is true then
  if j.opened_at is not null or a.recovery_frozen_at is not null then raise exception 'Recovery already opened' using errcode='40001';end if;
 else
  if j.assertion_id is distinct from p_assertion or j.opened_at is null or a.recovery_frozen_at is null
  then raise exception 'Recovery unavailable' using errcode='40001';end if;
 end if;
 return j;
end $f$;

-- Begin job and freeze before external I/O. An inspect job requires an
-- exact unresolved durable operation; delete requires all calls positively
-- acknowledged and an existing canonical removal request for known bytes.
create function tw_attachment_http_private.recovery_open_v2(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype; d tw_identity.storage_dispatch_v2%rowtype;
 t jsonb; res uuid; target jsonb;
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 j:=tw_identity.storage_recovery_job_v2(p_job,p_operator,p_session,p_assertion,p_manifest,true);
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=j.attempt_id;
 res:=coalesce(a.applicant_reservation_id,a.output_reservation_id);
 if j.action='inspect' then
  if a.published_at is not null or a.phase not in ('executing','uncertain') then raise exception 'Inspection denied' using errcode='40001';end if;
  select * into strict d from tw_identity.storage_dispatch_v2 where operation_id=j.operation_id and attempt_id=a.attempt_id and state in ('spent','unknown');
  target:=jsonb_build_object('operationId',d.operation_id,'intentDigest',d.intent_digest,'action',d.action,'partNumber',d.part_number,
   'partLength',d.part_length,'partSha1',d.part_sha1,'partSha256',d.part_sha256);
 else
  if a.phase<>'stored' or a.generation is null or exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and state<>'acknowledged')
   or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id)<>case when a.transfer_kind='single' then 1 else a.part_count+2 end
  then raise exception 'Deletion denied' using errcode='40001';end if;
  if a.applicant_reservation_id is not null then t:=tw_attachment_http_private.cleanup_applicant_target(res,a.destination_id,a.fingerprint,a.mode);
  else t:=tw_attachment_http_private.cleanup_output_target(res,a.destination_id,a.fingerprint,a.mode);end if;
  if t->>'reservationId' is distinct from res::text or t->>'destinationId' is distinct from a.destination_id::text
   or t->>'objectId' is distinct from a.object_id::text or t->>'generation' is distinct from a.generation
   or (t->>'cleanupKey' ~ '^[0-9a-f-]{36}$') is not true then raise exception 'Removal scope conflict' using errcode='40001';end if;
  j.cleanup_key:=(t->>'cleanupKey')::uuid;target:=null;
 end if;
 update tw_identity.storage_attempts_v2 set recovery_frozen_at=clock_timestamp() where attempt_id=a.attempt_id;
 update tw_identity.storage_recovery_jobs_v2 set assertion_id=p_assertion,opened_at=clock_timestamp(),cleanup_key=j.cleanup_key where job_id=p_job;
 return jsonb_build_object('jobId',j.job_id,'attemptId',a.attempt_id,'action',j.action,'reservationId',res,'objectId',a.object_id,
 'destinationId',a.destination_id,'fingerprint',a.fingerprint,'mode',a.mode,'kind',a.transfer_kind,'bytes',a.expected_bytes,
 'sha256',a.expected_sha256,'expiresAt',floor(extract(epoch from a.expires_at)*1000)::bigint,'jobExpiresAt',floor(extract(epoch from j.expires_at)*1000)::bigint,
 'partBytes',a.part_bytes,'partCount',a.part_count,'providerId',a.provider_session,'generation',a.generation,'cleanupKey',j.cleanup_key,'operation',target);
end $f$;

-- Record positive facts, not an authorization to resume or reclaim.
-- Machine-side read-only provider checks must establish provenance.
create function tw_attachment_http_private.recovery_observe_v2(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,
 p_operation uuid,p_intent text,p_provider text,p_digest text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype; d tw_identity.storage_dispatch_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 j:=tw_identity.storage_recovery_job_v2(p_job,p_operator,p_session,p_assertion,p_manifest,false);
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=j.attempt_id;
 select * into strict d from tw_identity.storage_dispatch_v2 where operation_id=j.operation_id and attempt_id=a.attempt_id;
 if j.action<>'inspect' or p_operation is distinct from d.operation_id or p_intent is distinct from d.intent_digest
 or d.state not in ('spent','unknown') or p_provider is null or p_provider !~ '^[A-Za-z0-9._-]{1,512}$'
 or p_digest is null or p_digest !~ '^[0-9a-f]{64}$'
 or (d.action in ('part','finish') and p_provider is distinct from a.provider_session)
 then raise exception 'Observation conflict' using errcode='40001';end if;
 update tw_identity.storage_recovery_jobs_v2 set evidence=jsonb_build_object('kind','positive-observation','providerId',p_provider,
 'operationId',p_operation,'intentDigest',p_intent,'evidenceDigest',p_digest),completed_at=clock_timestamp() where job_id=p_job;
 return true;
end $f$;

-- A separate independent terminal proof is mandatory. SQL only retains
-- its digest and expiry, not proof of provenance. Actual verifier and
-- durable barrier must be established before execution/grants.
create function tw_attachment_http_private.recovery_spend_delete_v2(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,
 p_terminal text,p_expires bigint)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare j tw_identity.storage_recovery_jobs_v2%rowtype; e timestamptz;
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 j:=tw_identity.storage_recovery_job_v2(p_job,p_operator,p_session,p_assertion,p_manifest,false);
 if p_expires is null or p_expires<=0 or p_terminal is null or p_terminal !~ '^[0-9a-f]{64}$'
 or j.action<>'delete' or j.deletion_spent_at is not null or j.cleanup_key is null then raise exception 'Deletion unavailable' using errcode='40001';end if;
 e:=to_timestamp(p_expires::numeric/1000);
 if e<=clock_timestamp() or e>least(j.expires_at,clock_timestamp()+interval '5 minutes') then raise exception 'Evidence expired' using errcode='42501';end if;
 update tw_identity.storage_recovery_jobs_v2 set terminal_digest=p_terminal,terminal_expires_at=e,deletion_spent_at=clock_timestamp() where job_id=p_job;
 return true;
end $f$;

-- Only an acknowledged exact provider delete followed by bounded absence
-- verification and revalidated independent terminal barrier can call this.
-- Existing canonical completion checks removal scope, references, draft
-- and generation. No release by absence, expiry or observation alone.
create function tw_attachment_http_private.recovery_finish_delete_v2(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,
 p_terminal text,p_evidence text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype; res uuid;
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 j:=tw_identity.storage_recovery_job_v2(p_job,p_operator,p_session,p_assertion,p_manifest,false);
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=j.attempt_id;
 if j.action<>'delete' or j.deletion_spent_at is null or j.terminal_digest is distinct from p_terminal
 or j.terminal_expires_at<=clock_timestamp() or p_evidence is null or p_evidence !~ '^[0-9a-f]{64}$'
 or a.phase<>'stored' or a.generation is null then raise exception 'Deletion completion denied' using errcode='40001';end if;
 res:=coalesce(a.applicant_reservation_id,a.output_reservation_id);
 if a.applicant_reservation_id is not null then
  if tw_attachment_http_private.cleanup_applicant_finish(res,j.cleanup_key,a.object_id,a.generation,a.destination_id,a.fingerprint,a.mode) is distinct from true then raise exception 'Release conflict';end if;
  if not exists(select 1 from tw_identity.attachment_reservations where id=res and released_at is not null and release_reason='verified_absent') then raise exception 'Release conflict';end if;
 else
  if tw_attachment_http_private.cleanup_output_finish(res,j.cleanup_key,a.object_id,a.generation,a.destination_id,a.fingerprint,a.mode) is distinct from true then raise exception 'Release conflict';end if;
  if not exists(select 1 from tw_identity.approval_output_reservations where id=res and released_at is not null) then raise exception 'Release conflict';end if;
 end if;
 if j.terminal_expires_at<=clock_timestamp() then raise exception 'Evidence expired';end if;
 update tw_identity.storage_attempts_v2 set cleaned_at=clock_timestamp() where attempt_id=a.attempt_id;
 update tw_identity.storage_recovery_jobs_v2 set evidence=jsonb_build_object('kind','acknowledged-deletion','terminalDigest',p_terminal,'evidenceDigest',p_evidence),
 completed_at=clock_timestamp() where job_id=p_job;
 return true;
end $f$;

-- Fixed invoker functions, no execution grants in this draft.
create function public.tw_attachment_http_v2_recovery_open(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.recovery_open_v2(p_job,p_operator,p_session,p_assertion,p_manifest) $f$;
create function public.tw_attachment_http_v2_recovery_observe(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,p_operation uuid,p_intent text,p_provider text,p_digest text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.recovery_observe_v2(p_job,p_operator,p_session,p_assertion,p_manifest,p_operation,p_intent,p_provider,p_digest) $f$;
create function public.tw_attachment_http_v2_recovery_spend_delete(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,p_terminal text,p_expires bigint)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.recovery_spend_delete_v2(p_job,p_operator,p_session,p_assertion,p_manifest,p_terminal,p_expires) $f$;
create function public.tw_attachment_http_v2_recovery_finish_delete(p_job uuid,p_operator uuid,p_session uuid,p_assertion uuid,p_manifest jsonb,p_terminal text,p_evidence text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.recovery_finish_delete_v2(p_job,p_operator,p_session,p_assertion,p_manifest,p_terminal,p_evidence) $f$;
revoke all on tw_identity.storage_recovery_jobs_v2 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
revoke all on function tw_identity.storage_freeze_dispatch_v2(),tw_identity.storage_freeze_attempt_v2(),
 tw_identity.storage_recovery_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean),
 tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb),
 tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text),
 tw_attachment_http_private.recovery_spend_delete_v2(uuid,uuid,uuid,uuid,jsonb,text,bigint),
 tw_attachment_http_private.recovery_finish_delete_v2(uuid,uuid,uuid,uuid,jsonb,text,text),
 public.tw_attachment_http_v2_recovery_open(uuid,uuid,uuid,uuid,jsonb),
 public.tw_attachment_http_v2_recovery_observe(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text),
 public.tw_attachment_http_v2_recovery_spend_delete(uuid,uuid,uuid,uuid,jsonb,text,bigint),
 public.tw_attachment_http_v2_recovery_finish_delete(uuid,uuid,uuid,uuid,jsonb,text,text)
 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No raw grants, trigger owner assignment, job provisioning, cancel of
-- incomplete uploads, release of unresolved writes, or actual execution.
rollback;
