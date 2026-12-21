-- 13D9J — consolidated canonical v2 storage candidate (13D9B–I).
-- NOT an executable migration. This document is the consolidated candidate
-- for v2 only, not the earlier D2 domain migrations or 13D7 machine foundation.
-- Do not execute in production or remove the interlock. Original drafts are
-- retained as history; do not apply separately or in addition to this file.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9J inactive: reviewed D2 schema, machine foundation, cutover, admission and role/credential prerequisites not established';
end $interlock$;

-- Precondition catalog guards are proposed migration logic, not live checks.
-- Existing canonical domain and machine infrastructure must already exist.
do $prereq$
declare r text; f text;
begin
 foreach r in array array['tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'] loop
  if not exists(select 1 from pg_catalog.pg_roles where rolname=r and not(rolcanlogin or rolinherit or rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls))
  then raise exception 'Machine role prerequisite unavailable';end if;
 end loop;
 if exists(select 1 from pg_catalog.pg_roles r where r.rolname in ('tw_attachment_http_transfer','tw_attachment_http_cleanup') and pg_catalog.pg_has_role('authenticator',r.oid,'MEMBER'))
 then raise exception 'Machine roles must remain unregistered during migration';end if;
 foreach f in array array['tw_identity.attachment_transfer_context(uuid,integer)','tw_identity.output_transfer_context(uuid,uuid,integer)',
 'tw_identity.claim_attachment_transfer(uuid,integer)','tw_identity.record_attachment_stored(uuid,uuid,uuid,text)',
 'tw_identity.record_output_stored(uuid,uuid,uuid,text)','tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)',
 'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)','tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)',
 'tw_identity.require_multipart_ledger()','tw_identity.require_output_draft_scope(uuid,uuid)',
 'tw_attachment_http_private.machine_ok(text)','tw_attachment_http_private.bind_actor(uuid,uuid)','tw_attachment_http_private.bind_manifest(jsonb,boolean)'] loop
  if pg_catalog.to_regprocedure(f) is null then raise exception 'Canonical function prerequisite unavailable';end if;
 end loop;
 if exists(select 1 from pg_catalog.pg_roles where rolname='tw_storage_v2_registry_owner') then raise exception 'Registry role already exists';end if;
end $prereq$;
-- No policy seeds; all operations denied without reviewed budget rows.


-- ===== attempt-13d9b =====
-- No client-facing schema, role membership, grants or gate changes.
-- A later migration must atomically bind existing canonical reservation,
-- claim and accounting rows before an attempt can be inserted.
create table tw_identity.storage_attempts_v2 (
 attempt_id uuid primary key,
 applicant_reservation_id uuid unique references tw_identity.attachment_reservations(id),
 output_reservation_id uuid unique references tw_identity.approval_output_reservations(id),
 output_draft_id uuid references tw_identity.approval_output_drafts(id),
 submission_id uuid not null references tw_identity.data_submissions(id),
 actor_id uuid not null references tw_identity.principals(id),
 session_id uuid not null,
 destination_id uuid not null references tw_identity.attachment_destinations(id),
 fingerprint text not null check(fingerprint ~ '^[0-9a-f]{64}$'),
 mode text not null check(mode in ('byos','talaworks_managed')),
 object_id uuid not null unique,
 draft_revision integer not null check(draft_revision>0),
 case_revision integer check(case_revision>0),
 expected_bytes bigint not null check(expected_bytes between 1 and 10485760),
 expected_sha256 text not null check(expected_sha256 ~ '^[0-9a-f]{64}$'),
 expected_mime text not null check(length(expected_mime) between 1 and 128),
 transfer_kind text not null check(transfer_kind in ('single','multipart')),
 part_bytes bigint,
 part_count integer,
 phase text not null default 'reserved' check(phase in ('reserved','executing','uncertain','stored')),
 generation text check(generation ~ '^[A-Za-z0-9._-]{1,512}$'),
 provider_session text check(provider_session ~ '^[A-Za-z0-9._-]{1,512}$'),
 created_at timestamptz not null default clock_timestamp(),
 expires_at timestamptz not null,
 unique(destination_id,generation),
 unique(destination_id,provider_session),
 check(expires_at>created_at),
 check((applicant_reservation_id is not null and output_reservation_id is null and output_draft_id is null and case_revision is null)
    or (applicant_reservation_id is null and output_reservation_id is not null and output_draft_id is not null and case_revision is not null)),
 check((transfer_kind='single' and part_bytes is null and part_count is null and provider_session is null)
    or (transfer_kind='multipart' and part_bytes is not null and part_count is not null and part_bytes between 5000000 and expected_bytes-1 and part_count between 2 and 10000 and part_count=(expected_bytes+part_bytes-1)/part_bytes)),
 check((phase='stored')=(generation is not null)),
 check(transfer_kind<>'multipart' or generation is null or (provider_session is not null and generation=provider_session))
);

-- Each mutation gets a distinct one-use operation identity and exact
-- argument digest (keyed by trusted host, excluding persisted secrets).
-- An outstanding operation is treated as uncertain after loss of its
-- acknowledgment, even if an HTTP request was never actually sent.
create table tw_identity.storage_dispatch_v2 (
 operation_id uuid primary key,
 attempt_id uuid not null references tw_identity.storage_attempts_v2(attempt_id),
 sequence integer not null check(sequence between 1 and 10002),
 action text not null check(action in ('put','start','part','finish')),
 part_number integer,
 part_length bigint,
 part_sha1 text,
 part_sha256 text,
 intent_digest text not null check(intent_digest ~ '^[0-9a-f]{64}$'),
 state text not null default 'spent' check(state in ('spent','acknowledged','unknown')),
 spent_at timestamptz not null default clock_timestamp(),
 observed_at timestamptz,
 result_digest text check(result_digest ~ '^[0-9a-f]{64}$'),
 unique(attempt_id,sequence),
 check((action='part' and part_number is not null and part_number between 1 and 10000
        and part_length is not null and part_length between 1 and 10485760
        and part_sha1 is not null and part_sha1 ~ '^[0-9a-f]{40}$'
        and part_sha256 is not null and part_sha256 ~ '^[0-9a-f]{64}$')
    or (action<>'part' and part_number is null and part_length is null and part_sha1 is null and part_sha256 is null)),
 check((state='spent' and observed_at is null and result_digest is null)
    or (state='unknown' and observed_at is not null and result_digest is null)
    or (state='acknowledged' and observed_at is not null and result_digest is not null)),
 check(observed_at is null or observed_at>=spent_at)
);
create unique index storage_dispatch_v2_pending on tw_identity.storage_dispatch_v2(attempt_id)
 where state in ('spent','unknown');
create unique index storage_dispatch_v2_part on tw_identity.storage_dispatch_v2(attempt_id,part_number)
 where action='part';
create unique index storage_dispatch_v2_once on tw_identity.storage_dispatch_v2(attempt_id,action)
 where action<>'part';

alter table tw_identity.storage_attempts_v2 enable row level security;
alter table tw_identity.storage_dispatch_v2 enable row level security;

-- INTERNAL ONLY: this function is NOT an authorization boundary. The
-- future canonical wrapper must prove actor/session, exact claim, active
-- quota hold, reviewed destination and operation parameters in this same
-- transaction. No wrapper/EXECUTE grant is supplied now.
-- Return true only for the first durable spend. False is NEVER permission
-- to re-dispatch. Dispatch requires acknowledged transaction commit.
create function tw_identity.storage_spend_v2(
 p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,
 p_part integer,p_length bigint,p_sha1 text,p_sha256 text
) returns boolean language plpgsql security invoker set search_path='' as $fn$
declare a tw_identity.storage_attempts_v2%rowtype;
 d tw_identity.storage_dispatch_v2%rowtype;
 n integer;
begin
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt for update;
 select * into d from tw_identity.storage_dispatch_v2 where operation_id=p_operation;
 if found then
  if (d.attempt_id,d.sequence,d.action,d.intent_digest,d.part_number,d.part_length,d.part_sha1,d.part_sha256)
     is distinct from (p_attempt,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256) then
   raise exception 'Operation conflict' using errcode='40001';
  end if;
  return false;
 end if;
 if a.phase not in ('reserved','executing') or a.expires_at<=clock_timestamp() or
    exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and state<>'acknowledged') then
  raise exception 'Attempt unavailable' using errcode='40001';
 end if;
 select count(*)::integer into n from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt;
 if p_sequence is distinct from n+1 or p_action is null or p_intent is null then
  raise exception 'Operation sequence conflict' using errcode='40001';
 end if;
 if a.transfer_kind='single' then
  if n<>0 or p_action<>'put' then raise exception 'Invalid single operation' using errcode='40001';end if;
 elsif n=0 then
  if p_action<>'start' then raise exception 'Invalid multipart start' using errcode='40001';end if;
 elsif a.provider_session is null then
  raise exception 'Multipart provider session unavailable' using errcode='40001';
 elsif n<=a.part_count then
  if p_action<>'part' or p_part is distinct from n or
     p_length is distinct from least(a.part_bytes,a.expected_bytes-(n-1)::bigint*a.part_bytes) then
   raise exception 'Invalid multipart geometry' using errcode='40001';
  end if;
 elsif n=a.part_count+1 then
  if p_action<>'finish' then raise exception 'Invalid multipart finish' using errcode='40001';end if;
 else raise exception 'Multipart sequence exhausted' using errcode='40001';
 end if;
 insert into tw_identity.storage_dispatch_v2(operation_id,attempt_id,sequence,action,intent_digest,part_number,part_length,part_sha1,part_sha256)
 values(p_operation,p_attempt,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);
 update tw_identity.storage_attempts_v2 set phase='executing' where attempt_id=p_attempt;
 return true;
end $fn$;

-- Positive provider observation only. Exact canonical provider/credential
-- verification MUST be implemented by the later private wrapper; this
-- routine validates consistency, not provenance. No publication or release.
-- Late acknowledged evidence after uncertainty is not accepted here.
create function tw_identity.storage_observe_v2(
 p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_provider text
) returns boolean language plpgsql security invoker set search_path='' as $fn$
declare a tw_identity.storage_attempts_v2%rowtype;
 d tw_identity.storage_dispatch_v2%rowtype;
begin
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt for update;
 select * into strict d from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation for update;
 if d.intent_digest is distinct from p_intent or p_result is null or p_result !~ '^[0-9a-f]{64}$' then
  raise exception 'Observation conflict' using errcode='40001';
 end if;
 if d.state='acknowledged' then
  if d.result_digest is distinct from p_result or
    (case when d.action='put' then a.generation else a.provider_session end) is distinct from p_provider then
   raise exception 'Observation conflict' using errcode='40001';
  end if;
  return false;
 end if;
 if a.phase<>'executing' or d.state<>'spent' or p_provider is null or p_provider !~ '^[A-Za-z0-9._-]{1,512}$' then
  raise exception 'Observation unavailable' using errcode='40001';
 end if;
 if d.action='put' then
  update tw_identity.storage_attempts_v2 set phase='stored',generation=p_provider where attempt_id=p_attempt;
 elsif d.action='start' then
  if a.provider_session is not null then raise exception 'Provider session conflict' using errcode='40001';end if;
  update tw_identity.storage_attempts_v2 set provider_session=p_provider where attempt_id=p_attempt;
 elsif d.action in ('part','finish') then
  if a.provider_session is distinct from p_provider then raise exception 'Provider session conflict' using errcode='40001';end if;
  if d.action='finish' then
   update tw_identity.storage_attempts_v2 set phase='stored',generation=p_provider where attempt_id=p_attempt;
  end if;
 else raise exception 'Observation unavailable' using errcode='40001';
 end if;
 update tw_identity.storage_dispatch_v2 set state='acknowledged',observed_at=clock_timestamp(),result_digest=p_result where operation_id=p_operation;
 return true;
end $fn$;

create function tw_identity.storage_mark_unknown_v2(p_attempt uuid,p_operation uuid,p_intent text)
 returns void language plpgsql security invoker set search_path='' as $fn$
declare a tw_identity.storage_attempts_v2%rowtype;
begin
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt for update;
 if a.phase<>'executing' then raise exception 'Attempt unavailable' using errcode='40001';end if;
 update tw_identity.storage_dispatch_v2 set state='unknown',observed_at=clock_timestamp()
 where attempt_id=p_attempt and operation_id=p_operation and intent_digest=p_intent and state='spent';
 if not found then raise exception 'Unknown operation' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set phase='uncertain' where attempt_id=p_attempt;
end $fn$;

revoke all on tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2 from public,anon,authenticated,service_role;
revoke all on function tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_observe_v2(uuid,uuid,text,text,text),
 tw_identity.storage_mark_unknown_v2(uuid,uuid,text) from public,anon,authenticated,service_role;
-- No grants, policies, registration, publication, deletion or capacity release.
-- Future integration must review effective grants (including inherited and
-- default grants), cross-legacy uniqueness, RLS, existing data and rollback.

-- ===== capacity-13d9c =====
-- No seeded limits. Absence means deny. Bounds are administrative hard
-- ceilings, not a recommendation to set these values or a measured budget.
create table tw_identity.storage_attempt_budget_v2 (
 singleton boolean primary key check(singleton),
 max_held_attempts integer not null check(max_held_attempts between 1 and 1024),
 max_held_bytes bigint not null check(max_held_bytes between 1 and 10737418240)
);
create table tw_identity.storage_destination_budget_v2 (
 destination_id uuid primary key references tw_identity.attachment_destinations(id),
 max_held_attempts integer not null check(max_held_attempts between 1 and 1024),
 max_held_bytes bigint not null check(max_held_bytes between 1 and 10737418240)
);
alter table tw_identity.storage_attempt_budget_v2 enable row level security;
alter table tw_identity.storage_destination_budget_v2 enable row level security;
create index storage_attempts_v2_destination on tw_identity.storage_attempts_v2(destination_id);
-- No publication/release state yet. ALL attempt rows consume uncertainty
-- budget, including reserved, executing, uncertain and stored. Publication
-- may remove this extra admission hold only in a later reviewed transition.
-- The existing unreleased reservation remains the physical quota charge.

-- Global budget row serializes admission across destinations. Acquire it
-- FIRST, before canonical context acquires org/group/submission/draft/
-- reservation/destination locks. All future v2 writers and budget updates
-- must honor this ordering. No external provider I/O under these locks.
create function tw_identity.storage_lock_budget_v2() returns void
language plpgsql security invoker set search_path='' as $f$
begin
 perform 1 from tw_identity.storage_attempt_budget_v2 where singleton for update;
 if not found then raise exception 'Storage admission unavailable' using errcode='42501';end if;
end $f$;

-- Reuses existing destination_charged_bytes: counts both unreleased
-- reservation families exactly once. No extra addition of held attempt
-- bytes to canonical charged bytes. Separate admission ceiling prevents
-- unlimited ambiguous storage effects. All attempt inserts must use this
-- same transaction and the singleton lock; do not grant raw table writes.
create function tw_identity.storage_check_budget_v2(p_destination uuid,p_new_bytes bigint,p_new_count integer)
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
 select count(*),coalesce(sum(expected_bytes),0) into n,total from tw_identity.storage_attempts_v2;
 select count(*),coalesce(sum(expected_bytes),0) into dn,dt from tw_identity.storage_attempts_v2 where destination_id=p_destination;
 if n+p_new_count>g.max_held_attempts or total+p_new_bytes>g.max_held_bytes
 or dn+p_new_count>d.max_held_attempts or dt+p_new_bytes>d.max_held_bytes then
  raise exception 'Storage admission capacity exceeded' using errcode='40001';
 end if;
end $f$;

-- Shared canonical context: exact existing reservation and claim, session,
-- actor, case/draft revisions, destination binding and nonreleased charge.
-- Machine authentication and actor/manifest binding belong to fixed private
-- wrappers below; this routine is not independently callable by clients.
-- All operations are in one transaction; mismatch rolls back the claim.
create function tw_identity.storage_claim_v2(
 p_actor uuid,p_session uuid,p_submission uuid,p_draft uuid,p_res uuid,
 p_case_revision integer,p_revision integer,p_kind text
) returns jsonb language plpgsql security invoker set search_path='' as $f$
declare r tw_identity.attachment_reservations%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
 d tw_identity.approval_output_drafts%rowtype;
 t tw_identity.attachment_transfer_attempts%rowtype;
 claim jsonb; manifest jsonb; binding jsonb; dst uuid; obj uuid; aid uuid;
 n bigint; h text; mime text; expiry timestamptz; part_size bigint; parts integer;
begin
 if p_actor is null or p_session is null or p_submission is null or p_res is null
 or p_revision is null or p_revision<1
 or (p_case_revision is null and (p_draft is null or p_kind is distinct from 'single')) or (p_case_revision is not null and p_case_revision<1)
 or p_kind is null or p_kind not in ('single','multipart')
 or tw_identity.actor() is distinct from p_actor
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from p_session::text then
  raise exception 'Access denied' using errcode='42501';
 end if;
 perform tw_identity.storage_lock_budget_v2();
 if p_draft is null then
  r:=tw_identity.attachment_transfer_context(p_res,p_revision);
  if r.submission_id is distinct from p_submission or r.applicant_id is distinct from p_actor
   or p_case_revision<>p_revision or r.released_at is not null then raise exception 'Access denied' using errcode='42501';end if;
  dst:=r.destination_id;obj:=r.object_id;n:=r.expected_bytes;h:=r.expected_sha256;mime:=r.expected_mime;expiry:=r.expires_at;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(p_submission,p_draft);
  o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=p_draft;
  if d.submission_id is distinct from p_submission or (p_case_revision is not null and d.case_revision is distinct from p_case_revision)
   or o.released_at is not null then raise exception 'Access denied' using errcode='42501';end if;
  p_case_revision:=d.case_revision;
  dst:=o.destination_id;obj:=o.object_id;n:=o.expected_bytes;h:=o.expected_sha256;mime:=o.expected_mime;expiry:=o.expires_at;
 end if;
 manifest:=nullif(current_setting('tw.runtime_destinations',true),'')::jsonb;
 select x into strict binding from jsonb_array_elements(manifest) x where x->>'destinationId'=dst::text;
 if tw_identity.physical_binding_matches(dst,binding->>'mode',binding->>'fingerprint') is distinct from true
 or tw_identity.runtime_destination_configured(dst) is distinct from true
 or expiry<=clock_timestamp() then raise exception 'Destination unavailable' using errcode='42501';end if;
 -- Refuse any legacy multipart binding or alternate reservation with the
 -- same physical object ID, including released rows. New ledger UNIQUE
 -- covers v2 attempts; all legacy writers must be disabled or integrated.
 if exists(select 1 from tw_identity.multipart_upload_sessions m
  where m.object_id=obj or m.applicant_reservation_id=case when p_draft is null then p_res end
  or m.output_reservation_id=case when p_draft is not null then p_res end)
 or exists(select 1 from tw_identity.attachment_reservations x where x.object_id=obj and (p_draft is not null or x.id<>p_res))
 or exists(select 1 from tw_identity.approval_output_reservations x where x.object_id=obj and (p_draft is null or x.id<>p_res))
 or exists(select 1 from tw_identity.storage_attempts_v2 x where x.object_id=obj) then
  raise exception 'Storage attempt unavailable' using errcode='40001';
 end if;
 perform tw_identity.storage_check_budget_v2(dst,n,1);
 if p_kind='multipart' then
  perform tw_identity.require_multipart_ledger();
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled) then raise exception 'Multipart commit unavailable' using errcode='42501';end if;
  if n<=5000000 then raise exception 'Invalid multipart size' using errcode='22023';end if;
  part_size:=least(n-1,greatest(8388608::bigint,(n+9999)/10000));
  parts:=((n+part_size-1)/part_size)::integer;
 end if;
 -- Reuse established canonical one-use claim. No separate reservation,
 -- capacity charge or provider allocation is created here.
 if p_draft is null then
  claim:=tw_identity.claim_attachment_transfer(p_res,p_revision);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=p_res for update;
  aid:=t.attempt_id;
  if t.state<>'claimed' or t.generation is not null or t.draft_revision<>p_revision then
   raise exception 'Claim unavailable' using errcode='40001';end if;
 else
  claim:=tw_identity.service_claim_output_attachment(p_submission,p_draft,p_res,p_revision);
  select * into strict o from tw_identity.approval_output_reservations where id=p_res for update;
  aid:=o.attempt_id;
  if aid is null or o.generation is not null or o.committed_at is not null
   or o.claim_revision is distinct from p_revision then raise exception 'Claim unavailable' using errcode='40001';end if;
 end if;
 if aid is null or claim->>'attemptId' is distinct from aid::text or claim->>'objectId' is distinct from obj::text
 or claim->>'reservationId' is distinct from p_res::text or claim->>'destinationId' is distinct from dst::text
 or claim->>'expectedBytes' is distinct from n::text or claim->>'expectedSha256' is distinct from h
 or claim->>'expectedMime' is distinct from mime then raise exception 'Claim conflict' using errcode='40001';end if;
 insert into tw_identity.storage_attempts_v2(attempt_id,applicant_reservation_id,output_reservation_id,output_draft_id,
 submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,draft_revision,case_revision,
 expected_bytes,expected_sha256,expected_mime,transfer_kind,part_bytes,part_count,expires_at)
 values(aid,case when p_draft is null then p_res end,case when p_draft is not null then p_res end,p_draft,
 p_submission,p_actor,p_session,dst,binding->>'fingerprint',binding->>'mode',obj,p_revision,
 case when p_draft is not null then p_case_revision end,n,h,mime,p_kind,part_size,parts,expiry);
 -- Private machine response only; never serialize to browser.
 return claim||jsonb_build_object('mode',binding->>'mode','fingerprint',binding->>'fingerprint',
 'transferKind',p_kind,'partBytes',part_size,'partCount',parts,'caseRevision',p_case_revision,'slotId',case when p_draft is null then r.slot_id else o.slot_id end);
end $f$;

-- Before each new spend, revalidate the exact original claim and live
-- domain context under the global lock. Canonical lock ordering first;
-- acquire the v2 attempt row only in storage_spend_v2 afterwards.
create function tw_identity.storage_authorized_spend_v2(
 p_actor uuid,p_session uuid,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,
 p_part integer,p_length bigint,p_sha1 text,p_sha256 text
) returns boolean language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype;
 t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
 d tw_identity.approval_output_drafts%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if p_actor is distinct from a.actor_id or p_session is distinct from a.session_id
 or tw_identity.actor() is distinct from a.actor_id
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from a.session_id::text
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true then
  raise exception 'Access denied' using errcode='42501';
 end if;
 if a.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(a.applicant_reservation_id,a.draft_revision);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.applicant_id is distinct from a.actor_id or r.submission_id is distinct from a.submission_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state<>'claimed' or t.generation is not null then raise exception 'Claim conflict' using errcode='40001';end if;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is not null or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Claim conflict' using errcode='40001';end if;
 end if;
 perform tw_identity.storage_check_budget_v2(a.destination_id,0,0);
 return tw_identity.storage_spend_v2(p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);
end $f$;

-- Future fixed private machine wrappers, intentionally NO role grants or
-- public invoker wrappers. Authenticate original machine before binding
-- actor/manifest. Restore transaction-local context on successful return.
create function tw_attachment_http_private.claim_v2(
 p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,
 p_case_revision integer,p_revision integer,p_kind text
) returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_claim_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function tw_attachment_http_private.spend_v2(
 p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,
 p_part integer,p_length bigint,p_sha1 text,p_sha256 text
) returns boolean language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 perform tw_identity.storage_lock_budget_v2();
 if p_action is distinct from 'put' or not exists(select 1 from tw_identity.storage_attempts_v2 where attempt_id=p_attempt and transfer_kind='single') then raise exception 'Single scope denied' using errcode='42501';end if;
 v:=tw_identity.storage_authorized_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

revoke all on tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2 from public,anon,authenticated,service_role;
revoke all on function tw_identity.storage_lock_budget_v2(),tw_identity.storage_check_budget_v2(uuid,bigint,integer),
 tw_identity.storage_claim_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text),
 tw_identity.storage_authorized_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text)
 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- Owner assignment, narrow internal grants, RLS and legacy cutover must
-- be integrated in a reviewed migration. No seed, EXECUTE grants, release,
-- canonical publication or live changes. No execution on an existing DB.

-- ===== object-isolation-13d9d =====
-- Execute only as part of reviewed migration with all writers stopped.
-- Access-exclusive locks cover backfill and trigger installation, not
-- existing external provider writes. Old credentials/versions must be
-- separately fenced before a future cutover.
lock table tw_identity.attachment_reservations,tw_identity.approval_output_reservations in access exclusive mode;
create table tw_identity.storage_object_identity_v2 (
 object_id uuid primary key,
 reservation_kind text not null check(reservation_kind in ('applicant','output')),
 reservation_id uuid not null,
 destination_id uuid not null references tw_identity.attachment_destinations(id),
 unique(reservation_kind,reservation_id)
);
alter table tw_identity.storage_object_identity_v2 enable row level security;
-- Include released reservations. Collision aborts; no conflict adoption,
-- auto-repair or reuse. Validate historical multipart/provider inventory
-- independently before execution; rows already deleted are not covered.
insert into tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id)
 select object_id,'applicant',id,destination_id from tw_identity.attachment_reservations
 union all
 select object_id,'output',id,destination_id from tw_identity.approval_output_reservations;
create function tw_identity.storage_register_object_v2() returns trigger
 language plpgsql security definer set search_path='' as $f$
declare k text;
begin
 if tg_table_schema<>'tw_identity' then raise exception 'Object registry denied' using errcode='42501';end if;
 if tg_table_name='attachment_reservations' then k:='applicant';
 elsif tg_table_name='approval_output_reservations' then k:='output';
 else raise exception 'Object registry denied' using errcode='42501';end if;
 if tg_op='UPDATE' then
  if (new.id,new.object_id,new.destination_id) is distinct from (old.id,old.object_id,old.destination_id) then
   raise exception 'Object identity immutable' using errcode='40001';
  end if;
 elsif tg_op='INSERT' then
  insert into tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id)
   values(new.object_id,k,new.id,new.destination_id);
 else raise exception 'Object registry denied' using errcode='42501';end if;
 return new;
end $f$;
-- AFTER INSERT: an unsuccessful ON CONFLICT DO NOTHING must not allocate
-- an orphan identity. An actual registry collision aborts the transaction.
create trigger storage_applicant_object_insert_v2 after insert on tw_identity.attachment_reservations
 for each row execute function tw_identity.storage_register_object_v2();
create trigger storage_output_object_insert_v2 after insert on tw_identity.approval_output_reservations
 for each row execute function tw_identity.storage_register_object_v2();
create trigger storage_applicant_object_immutable_v2 before update on tw_identity.attachment_reservations
 for each row execute function tw_identity.storage_register_object_v2();
create trigger storage_output_object_immutable_v2 before update on tw_identity.approval_output_reservations
 for each row execute function tw_identity.storage_register_object_v2();
-- Bind v2 ledger to registry. Composite FK ensures same opaque identity,
-- family, reservation and destination, not just a matching UUID.
alter table tw_identity.storage_object_identity_v2 add unique(object_id,reservation_kind,reservation_id,destination_id);
alter table tw_identity.storage_attempts_v2 add column reservation_kind text generated always as
 (case when applicant_reservation_id is not null then 'applicant' else 'output' end) stored;
alter table tw_identity.storage_attempts_v2 add column reservation_key uuid generated always as
 (coalesce(applicant_reservation_id,output_reservation_id)) stored;
alter table tw_identity.storage_attempts_v2 add constraint storage_attempt_object_identity_v2
 foreign key(object_id,reservation_kind,reservation_key,destination_id)
 references tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id);
revoke all on tw_identity.storage_object_identity_v2 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
revoke all on function tw_identity.storage_register_object_v2() from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No identity deletion, registry reset, feature flags or role grants.
-- Review dedicated trigger owner, inherited grants, RLS and no alternate
-- writers. This does not physically fence B2 or old runtime credentials.

-- ===== single-publication-13d9e =====
alter table tw_identity.storage_attempts_v2
 add column published_at timestamptz,
 add column publication_receipt jsonb,
 add constraint storage_publication_v2 check(
 (published_at is null and publication_receipt is null) or
 (published_at is not null and phase='stored' and generation is not null and publication_receipt is not null
 and jsonb_typeof(publication_receipt)='object' and published_at>=created_at));
-- Only acknowledged canonical publication removes an attempt from the
-- extra admission budget. Existing physical charge remains unchanged.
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
 select count(*),coalesce(sum(expected_bytes),0) into n,total from tw_identity.storage_attempts_v2 where published_at is null;
 select count(*),coalesce(sum(expected_bytes),0) into dn,dt from tw_identity.storage_attempts_v2 where destination_id=p_destination and published_at is null;
 if n+p_new_count>g.max_held_attempts or total+p_new_bytes>g.max_held_bytes
 or dn+p_new_count>d.max_held_attempts or dt+p_new_bytes>d.max_held_bytes then
  raise exception 'Storage admission capacity exceeded' using errcode='40001';
 end if;
end $f$;



-- Evidence-only context. No live user session needed to record known
-- bytes; original machine must be live and authorized. No publication.
-- Lock canonical reservation first under global admission lock; compare
-- all immutable facts and existing claim before recording positive evidence.
create function tw_identity.storage_single_record_v2(p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.phase<>'executing' or a.published_at is not null or
 not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation
 and sequence=1 and action='put' and state='spent' and intent_digest=p_intent) then
 raise exception 'Observation unavailable' using errcode='40001';end if;
 if a.applicant_reservation_id is not null then
  select * into strict r from tw_identity.attachment_reservations where id=a.applicant_reservation_id for update;
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'claimed' or t.generation is not null
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  perform tw_identity.record_attachment_stored(r.id,a.attempt_id,a.object_id,p_generation);
 else
  select * into strict o from tw_identity.approval_output_reservations where id=a.output_reservation_id for update;
  if o.released_at is not null or o.draft_id is distinct from a.output_draft_id or o.attempt_id is distinct from a.attempt_id
   or o.claim_revision is distinct from a.draft_revision or o.generation is not null or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  perform tw_identity.record_output_stored(o.id,a.attempt_id,a.object_id,p_generation);
 end if;
 if tw_identity.storage_observe_v2(p_attempt,p_operation,p_intent,p_result,p_generation) is distinct from true then
  raise exception 'Observation conflict' using errcode='40001';end if;
 return true;
end $f$;

-- Positive result provenance is a trusted machine responsibility; SQL
-- cannot authenticate a B2 HTTP response merely from a supplied digest.
-- Publication requires fresh live domain authorization and exact readback.
create function tw_identity.storage_publish_single_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; d tw_identity.approval_output_drafts%rowtype;
 v jsonb; slot uuid;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.phase<>'stored' or a.published_at is not null or a.expires_at<=clock_timestamp()
 or p_actor is distinct from a.actor_id or p_session is distinct from a.session_id or tw_identity.actor() is distinct from a.actor_id
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from a.session_id::text
 or (p_generation,p_bytes,p_sha256,p_mime) is distinct from (a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime)
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id)<>1
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and sequence=1 and action='put' and state='acknowledged' and result_digest is not null)
 then raise exception 'Publication unavailable' using errcode='42501';end if;
 if a.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(a.applicant_reservation_id,a.draft_revision);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state<>'stored' or t.generation is distinct from a.generation then raise exception 'Publication scope conflict' using errcode='40001';end if;
  slot:=r.slot_id;
  v:=tw_identity.commit_verified_attachment(r.id,a.attempt_id,a.draft_revision,a.object_id,p_generation,p_bytes,p_sha256,p_mime);
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Publication scope conflict' using errcode='40001';end if;
  slot:=o.slot_id;
  v:=tw_identity.service_commit_verified_output(a.submission_id,a.output_draft_id,o.id,a.attempt_id,a.draft_revision,a.object_id,p_generation,p_bytes,p_sha256,p_mime);
 end if;
 -- Exact existing redacted receipt. The committed record and release of
 -- the extra admission hold are atomic. Never release reservation bytes.
 if jsonb_typeof(v) is distinct from 'object' or
 (select array_agg(k order by k) from jsonb_object_keys(v) k) is distinct from
 (case when a.output_draft_id is null then array['attachmentId','bytes','mime','revision','slotId','submissionId']
 else array['attachmentId','bytes','draftId','mime','revision','slotId','submissionId'] end)
 or (v->>'attachmentId' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') is not true
 or v->>'submissionId' is distinct from a.submission_id::text or v->>'draftId' is distinct from a.output_draft_id::text
 or v->>'slotId' is distinct from slot::text or v->>'revision' is distinct from (a.draft_revision+1)::text
 or v->>'bytes' is distinct from a.expected_bytes::text or v->>'mime' is distinct from a.expected_mime
 then raise exception 'Publication receipt conflict' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set published_at=clock_timestamp(),publication_receipt=v
 where attempt_id=a.attempt_id and published_at is null and phase='stored' and generation=p_generation;
 if not found then raise exception 'Publication conflict' using errcode='40001';end if;
 return v;
end $f$;

-- Fixed machine wrappers; no direct browser authorization or grants.
create function tw_attachment_http_private.observe_single_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare m text:=current_setting('tw.runtime_destinations',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 v:=tw_identity.storage_single_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 return v;
end $f$;
create function tw_attachment_http_private.unknown_single_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare m text:=current_setting('tw.runtime_destinations',true); a tw_identity.storage_attempts_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.published_at is not null or not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Scope denied' using errcode='42501';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 return true;
end $f$;
create function tw_attachment_http_private.publish_single_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_publish_single_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

-- Fixed invoker entrypoints for the dedicated v2 machine client; denied to
-- all application roles. No activation or EXECUTE grants in this draft.
create function public.tw_attachment_http_v2_claim(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.claim_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind) $f$;
create function public.tw_attachment_http_v2_spend(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.spend_v2(p_actor,p_session,p_manifest,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256) $f$;
create function public.tw_attachment_http_v2_observe_single(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.observe_single_v2(p_manifest,p_attempt,p_operation,p_intent,p_result,p_generation) $f$;
create function public.tw_attachment_http_v2_unknown_single(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.unknown_single_v2(p_manifest,p_attempt,p_operation,p_intent) $f$;
create function public.tw_attachment_http_v2_publish_single(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.publish_single_v2(p_actor,p_session,p_manifest,p_attempt,p_generation,p_bytes,p_sha256,p_mime) $f$;
revoke all on function tw_identity.storage_single_record_v2(uuid,uuid,text,text,text),tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text),tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 public.tw_attachment_http_v2_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text),
 public.tw_attachment_http_v2_observe_single(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_unknown_single(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_publish_single(uuid,uuid,jsonb,uuid,text,bigint,text,text)
 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No new grants, owner assignment, cleanup, receipt replay or production activation.

-- ===== multipart-13d9f =====
-- No legacy multipart ledger row is created. v2 attempt ID is the private
-- provider metadata session and opaque application multipart session ID.
create function tw_identity.storage_multipart_live_v2(p_actor uuid,p_session uuid,p_attempt uuid) returns tw_identity.storage_attempts_v2
language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype;
 t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
 d tw_identity.approval_output_drafts%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 perform tw_identity.require_multipart_ledger();
 if a.transfer_kind<>'multipart' or a.published_at is not null or a.expires_at<=clock_timestamp()
 or p_actor is distinct from a.actor_id or p_session is distinct from a.session_id
 or tw_identity.actor() is distinct from a.actor_id
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from a.session_id::text
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true then
  raise exception 'Access denied' using errcode='42501';
 end if;
 if a.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(a.applicant_reservation_id,a.draft_revision);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.applicant_id is distinct from a.actor_id or r.submission_id is distinct from a.submission_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state is distinct from (case when a.phase='stored' then 'stored' else 'claimed' end) or t.generation is distinct from a.generation then raise exception 'Claim conflict' using errcode='40001';end if;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Claim conflict' using errcode='40001';end if;
 end if;
 return a;
end $f$;


create function tw_identity.storage_multipart_parts_v2(p_attempt uuid) returns jsonb
language sql stable security invoker set search_path='' as $f$
 select coalesce(jsonb_agg(jsonb_build_object('partNumber',d.part_number,'offset',(d.part_number-1)::bigint*a.part_bytes,
 'bytes',d.part_length,'sha1',d.part_sha1,'sha256',d.part_sha256) order by d.part_number),'[]'::jsonb)
 from tw_identity.storage_dispatch_v2 d join tw_identity.storage_attempts_v2 a on a.attempt_id=d.attempt_id
 where d.attempt_id=p_attempt and d.action='part' and d.state='acknowledged'
$f$;
create function tw_identity.storage_multipart_work_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype; slot uuid; parts jsonb; n integer; pending integer; blocked boolean; finishing boolean;
begin
 a:=tw_identity.storage_multipart_live_v2(p_actor,p_session,p_attempt);
 if a.submission_id is distinct from p_submission or a.output_draft_id is distinct from p_draft
 or coalesce(a.applicant_reservation_id,a.output_reservation_id) is distinct from p_res
 or coalesce(a.case_revision,a.draft_revision) is distinct from p_case_revision or a.draft_revision is distinct from p_revision
 then raise exception 'Multipart scope denied' using errcode='42501';end if;
 if p_draft is null then select slot_id into strict slot from tw_identity.attachment_reservations where id=p_res;
 else select slot_id into strict slot from tw_identity.approval_output_reservations where id=p_res;end if;
 parts:=tw_identity.storage_multipart_parts_v2(p_attempt);n:=jsonb_array_length(parts);
 select part_number into pending from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and action='part' and state<>'acknowledged';
 blocked:=exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and state<>'acknowledged');
 finishing:=exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and action='finish');
 return jsonb_build_object('claim',jsonb_build_object('reservationId',p_res,'attemptId',a.attempt_id,'objectId',a.object_id,
 'destinationId',a.destination_id,'draftRevision',a.draft_revision,'expectedBytes',a.expected_bytes,'expectedSha256',a.expected_sha256,
 'expectedMime',a.expected_mime,'allowedMimeTypes',jsonb_build_array(a.expected_mime),'expiresAt',floor(extract(epoch from a.expires_at)*1000)::bigint),
 'slotId',slot,'mode',a.mode,'fingerprint',a.fingerprint,'providerId',a.provider_session,'generation',a.generation,
 'intents',parts,'dispatchable',not blocked and a.phase in ('reserved','executing'),'progress',
 jsonb_build_object('sessionId',a.attempt_id,'bytes',a.expected_bytes,'partBytes',a.part_bytes,'partCount',a.part_count,
 'state',case when a.provider_session is null then 'start_pending' when finishing then 'finalize_pending' else 'uploading' end,
 'confirmedParts',n,'confirmedBytes',least(a.expected_bytes,n::bigint*a.part_bytes),'pendingPart',pending));
end $f$;

-- Provider reference and full ordered finish list must match canonical
-- positive observations in the same transaction that spends permission.
create function tw_identity.storage_multipart_spend_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_operation uuid,p_sequence integer,
 p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb)
 returns boolean language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
begin
 a:=tw_identity.storage_multipart_live_v2(p_actor,p_session,p_attempt);
 if p_action is null or p_action not in ('start','part','finish')
 or a.phase not in ('reserved','executing')
 or (p_action='start' and (p_provider is not null or a.provider_session is not null))
 or (p_action in ('part','finish') and (p_provider is null or p_provider is distinct from a.provider_session))
 or (p_action<>'finish' and p_parts is not null)
 or (p_action='finish' and (jsonb_typeof(p_parts) is distinct from 'array' or jsonb_array_length(p_parts)<>a.part_count
 or p_parts is distinct from tw_identity.storage_multipart_parts_v2(p_attempt)))
 then raise exception 'Multipart operation conflict' using errcode='40001';end if;
 perform tw_identity.storage_check_budget_v2(a.destination_id,0,0);
 return tw_identity.storage_authorized_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);
end $f$;

create function tw_identity.storage_multipart_record_v2(p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; op tw_identity.storage_dispatch_v2%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 select * into strict op from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation;
 if a.transfer_kind<>'multipart' or a.phase<>'executing' or a.published_at is not null or
 not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation
 and action in ('start','part','finish') and state='spent' and intent_digest=p_intent) then
 raise exception 'Observation unavailable' using errcode='40001';end if;
 if a.applicant_reservation_id is not null then
  select * into strict r from tw_identity.attachment_reservations where id=a.applicant_reservation_id for update;
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'claimed' or t.generation is not null
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  if op.action='finish' then perform tw_identity.record_attachment_stored(r.id,a.attempt_id,a.object_id,p_generation);end if;
 else
  select * into strict o from tw_identity.approval_output_reservations where id=a.output_reservation_id for update;
  if o.released_at is not null or o.draft_id is distinct from a.output_draft_id or o.attempt_id is distinct from a.attempt_id
   or o.claim_revision is distinct from a.draft_revision or o.generation is not null or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  if op.action='finish' then perform tw_identity.record_output_stored(o.id,a.attempt_id,a.object_id,p_generation);end if;
 end if;
 if tw_identity.storage_observe_v2(p_attempt,p_operation,p_intent,p_result,p_generation) is distinct from true then
  raise exception 'Observation conflict' using errcode='40001';end if;
 return true;
end $f$;


create function tw_identity.storage_publish_multipart_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; d tw_identity.approval_output_drafts%rowtype;
 v jsonb; slot uuid;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 perform tw_identity.require_multipart_ledger();
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled for share;
 if not found then raise exception 'Multipart commit unavailable' using errcode='42501';end if;
 if a.transfer_kind<>'multipart' or a.generation is distinct from a.provider_session or a.phase<>'stored' or a.published_at is not null or a.expires_at<=clock_timestamp()
 or p_actor is distinct from a.actor_id or p_session is distinct from a.session_id or tw_identity.actor() is distinct from a.actor_id
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from a.session_id::text
 or (p_generation,p_bytes,p_sha256,p_mime) is distinct from (a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime)
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id)<>a.part_count+2
 or exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and (state<>'acknowledged' or result_digest is null))
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and sequence=1 and action='start')
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and sequence=a.part_count+2 and action='finish')
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and action='part' and sequence=part_number+1 and part_number between 1 and a.part_count and part_length=least(a.part_bytes,a.expected_bytes-(part_number-1)::bigint*a.part_bytes))<>a.part_count
 then raise exception 'Publication unavailable' using errcode='42501';end if;
 if a.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(a.applicant_reservation_id,a.draft_revision);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state<>'stored' or t.generation is distinct from a.generation then raise exception 'Publication scope conflict' using errcode='40001';end if;
  slot:=r.slot_id;
  v:=tw_identity.commit_verified_attachment(r.id,a.attempt_id,a.draft_revision,a.object_id,p_generation,p_bytes,p_sha256,p_mime);
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Publication scope conflict' using errcode='40001';end if;
  slot:=o.slot_id;
  v:=tw_identity.service_commit_verified_output(a.submission_id,a.output_draft_id,o.id,a.attempt_id,a.draft_revision,a.object_id,p_generation,p_bytes,p_sha256,p_mime);
 end if;
 -- Exact existing redacted receipt. The committed record and release of
 -- the extra admission hold are atomic. Never release reservation bytes.
 if jsonb_typeof(v) is distinct from 'object' or
 (select array_agg(k order by k) from jsonb_object_keys(v) k) is distinct from
 (case when a.output_draft_id is null then array['attachmentId','bytes','mime','revision','slotId','submissionId']
 else array['attachmentId','bytes','draftId','mime','revision','slotId','submissionId'] end)
 or (v->>'attachmentId' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') is not true
 or v->>'submissionId' is distinct from a.submission_id::text or v->>'draftId' is distinct from a.output_draft_id::text
 or v->>'slotId' is distinct from slot::text or v->>'revision' is distinct from (a.draft_revision+1)::text
 or v->>'bytes' is distinct from a.expected_bytes::text or v->>'mime' is distinct from a.expected_mime
 then raise exception 'Publication receipt conflict' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set published_at=clock_timestamp(),publication_receipt=v
 where attempt_id=a.attempt_id and published_at is null and phase='stored' and generation=p_generation;
 if not found then raise exception 'Publication conflict' using errcode='40001';end if;
 return v;
end $f$;


create function tw_attachment_http_private.observe_multipart_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare m text:=current_setting('tw.runtime_destinations',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 v:=tw_identity.storage_multipart_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.unknown_multipart_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare m text:=current_setting('tw.runtime_destinations',true); a tw_identity.storage_attempts_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'multipart' or a.published_at is not null or not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Scope denied' using errcode='42501';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 return true;
end $f$;

create function tw_attachment_http_private.publish_multipart_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_publish_multipart_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;


create function tw_attachment_http_private.multipart_work_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_work_v2(p_actor,p_session,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function tw_attachment_http_private.multipart_spend_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,
 p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function public.tw_attachment_http_v2_multipart_work(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_work_v2(p_actor,p_session,p_manifest,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;
create function public.tw_attachment_http_v2_multipart_spend(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_spend_v2(p_actor,p_session,p_manifest,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts) $f$;
create function public.tw_attachment_http_v2_multipart_observe(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.observe_multipart_v2(p_manifest,p_attempt,p_operation,p_intent,p_result,p_generation) $f$;
create function public.tw_attachment_http_v2_multipart_unknown(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.unknown_multipart_v2(p_manifest,p_attempt,p_operation,p_intent) $f$;
create function public.tw_attachment_http_v2_multipart_publish(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.publish_multipart_v2(p_actor,p_session,p_manifest,p_attempt,p_generation,p_bytes,p_sha256,p_mime) $f$;
revoke all on function
 tw_identity.storage_multipart_live_v2(uuid,uuid,uuid),tw_identity.storage_multipart_parts_v2(uuid),
 tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text),tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text),
 tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_multipart_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 public.tw_attachment_http_v2_multipart_observe(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_multipart_unknown(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_multipart_publish(uuid,uuid,jsonb,uuid,text,bigint,text,text)
 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No public grants, role changes, cleanup or receipt replay.

-- ===== recovery-13d9g =====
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
 (to_jsonb(new)-array['cleaned_at','reservation_kind','reservation_key']) is distinct from (to_jsonb(old)-array['cleaned_at','reservation_kind','reservation_key']) or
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
 if j.action is distinct from 'inspect' then raise exception 'Destructive recovery unavailable' using errcode='42501';end if;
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
 raise exception 'Destructive recovery unavailable' using errcode='42501';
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
 raise exception 'Destructive recovery unavailable' using errcode='42501';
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

-- ===== cutover-13d9h =====
-- Exact external legacy mutation inventory derived from the existing
-- machine RPC maps. Retain ordinary reservation/read/domain RPCs. Include
-- cleanup targets: old cleanup cannot access v2 reservations.
-- Use catalog identity argument lists rather than guessed signatures.
-- Do not revoke owners or internal functions used by the future v2 wrappers.
do $cutover$
declare f record; role_name text; wanted text; seen integer;
begin
 foreach wanted in array array[
   'tw_attachment_http_claim',
   'tw_attachment_http_cleanup_applicant_finish',
   'tw_attachment_http_cleanup_applicant_target',
   'tw_attachment_http_cleanup_output_finish',
   'tw_attachment_http_cleanup_output_target',
   'tw_attachment_http_commit_verified',
   'tw_attachment_http_multipart_begin',
   'tw_attachment_http_multipart_cleanup_absent',
   'tw_attachment_http_multipart_cleanup_begin',
   'tw_attachment_http_multipart_commit',
   'tw_attachment_http_multipart_lookup',
   'tw_attachment_http_multipart_record',
   'tw_attachment_http_multipart_record_recovered',
   'tw_attachment_http_multipart_recovery_target',
   'tw_attachment_http_multipart_release_capacity',
   'tw_attachment_http_multipart_work',
   'tw_attachment_http_output_claim',
   'tw_attachment_http_output_commit_verified',
   'tw_attachment_http_output_record_stored',
   'tw_attachment_http_record_stored',
   'tw_attachment_http_staff_multipart_begin',
   'tw_attachment_http_staff_multipart_commit',
   'tw_attachment_http_staff_multipart_lookup',
   'tw_attachment_http_staff_multipart_record',
   'tw_attachment_http_staff_multipart_work'
 ] loop
  select count(*) into seen from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname=wanted;
  if seen<>1 then raise exception 'Legacy public mutation inventory changed';end if;
 end loop;
 for f in select n.nspname,p.proname,pg_catalog.pg_get_function_identity_arguments(p.oid) args,p.oid
  from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='public' and p.proname=any(array[
   'tw_attachment_http_claim',
   'tw_attachment_http_cleanup_applicant_finish',
   'tw_attachment_http_cleanup_applicant_target',
   'tw_attachment_http_cleanup_output_finish',
   'tw_attachment_http_cleanup_output_target',
   'tw_attachment_http_commit_verified',
   'tw_attachment_http_multipart_begin',
   'tw_attachment_http_multipart_cleanup_absent',
   'tw_attachment_http_multipart_cleanup_begin',
   'tw_attachment_http_multipart_commit',
   'tw_attachment_http_multipart_lookup',
   'tw_attachment_http_multipart_record',
   'tw_attachment_http_multipart_record_recovered',
   'tw_attachment_http_multipart_recovery_target',
   'tw_attachment_http_multipart_release_capacity',
   'tw_attachment_http_multipart_work',
   'tw_attachment_http_output_claim',
   'tw_attachment_http_output_commit_verified',
   'tw_attachment_http_output_record_stored',
   'tw_attachment_http_record_stored',
   'tw_attachment_http_staff_multipart_begin',
   'tw_attachment_http_staff_multipart_commit',
   'tw_attachment_http_staff_multipart_lookup',
   'tw_attachment_http_staff_multipart_record',
   'tw_attachment_http_staff_multipart_work'
  ])) or (n.nspname='tw_attachment_http_private' and p.proname=any(array[
   'claim',
   'cleanup_applicant_finish',
   'cleanup_applicant_target',
   'cleanup_output_finish',
   'cleanup_output_target',
   'commit_verified',
   'multipart_begin',
   'multipart_cleanup_absent',
   'multipart_cleanup_begin',
   'multipart_commit',
   'multipart_lookup',
   'multipart_record',
   'multipart_record_recovered',
   'multipart_recovery_target',
   'multipart_release_capacity',
   'multipart_work',
   'output_claim',
   'output_commit_verified',
   'output_record_stored',
   'record_stored',
   'staff_multipart_begin',
   'staff_multipart_commit',
   'staff_multipart_lookup',
   'staff_multipart_record',
   'staff_multipart_work'
  ]))
 loop
  execute format('revoke all on function %I.%I(%s) from public',f.nspname,f.proname,f.args);
  foreach role_name in array array['anon','authenticated','service_role','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_service','tw_attachment_cleanup','tw_attachment_api_login','tw_attachment_cleanup_login'] loop
   if exists(select 1 from pg_catalog.pg_roles where rolname=role_name) then
    execute format('revoke all on function %I.%I(%s) from %I',f.nspname,f.proname,f.args,role_name);
    if pg_catalog.has_function_privilege(role_name,f.oid,'EXECUTE') then raise exception 'Legacy execution still effective';end if;
   end if;
  end loop;
 end loop;
end $cutover$;

-- Block the old direct SQL login path as a separate requirement, including
-- connections already open and role inheritance. This draft does not
-- terminate sessions or change passwords/login roles. Disable/revoke all
-- legacy credentials and older Worker versions before running reviewed
-- cutover. No grant to v2 roles until exact ownership/ACL review.
-- Private legacy cleanup helpers remain callable by the dedicated future
-- recovery owner only as internal implementation; remove alternate access
-- paths, including old lower-level SECURITY DEFINER entrypoints.
-- Existing historical claimed/stored work requires explicit disposition,
-- not a new reservation or fabricated observation.
-- Unconditional interlock, no grants or activation.

-- ===== receipt-continuity-13d9i =====
-- Do not advertise a frozen multipart attempt as dispatchable.
create or replace function tw_identity.storage_multipart_live_v2(p_actor uuid,p_session uuid,p_attempt uuid) returns tw_identity.storage_attempts_v2
language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype;
 t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
 d tw_identity.approval_output_drafts%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 perform tw_identity.require_multipart_ledger();
 if a.transfer_kind<>'multipart' or a.recovery_frozen_at is not null or a.cleaned_at is not null or a.published_at is not null or a.expires_at<=clock_timestamp()
 or p_actor is distinct from a.actor_id or p_session is distinct from a.session_id
 or tw_identity.actor() is distinct from a.actor_id
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from a.session_id::text
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true then
  raise exception 'Access denied' using errcode='42501';
 end if;
 if a.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(a.applicant_reservation_id,a.draft_revision);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.applicant_id is distinct from a.actor_id or r.submission_id is distinct from a.submission_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state is distinct from (case when a.phase='stored' then 'stored' else 'claimed' end) or t.generation is distinct from a.generation then raise exception 'Claim conflict' using errcode='40001';end if;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Claim conflict' using errcode='40001';end if;
 end if;
 return a;
end $f$;



-- Exact reservation lookup; absence only permits the ordinary first claim
-- path. It cannot authorize replay of a provider mutation. Global lock
-- serializes the lookup with other v2 transitions; claim/spend must still
-- recheck their own predicates in their own transactions.
create function tw_identity.storage_multipart_discover_v2(
 p_actor uuid,p_session uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer
) returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype; w jsonb;
begin
 perform tw_identity.storage_lock_budget_v2();
 perform tw_identity.require_multipart_ledger();
 -- Check current canonical context even when no attempt exists; a null
 -- response cannot act as an oracle for another user's reservation.
 if p_draft is null then
  if p_case_revision is distinct from p_revision then raise exception 'Scope denied' using errcode='42501';end if;
  if (tw_identity.attachment_transfer_context(p_res,p_revision)).submission_id is distinct from p_submission
  then raise exception 'Scope denied' using errcode='42501';end if;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(p_submission,p_draft);
  perform tw_identity.output_transfer_context(p_draft,p_res,p_revision);
  if not exists(select 1 from tw_identity.approval_output_drafts where id=p_draft and submission_id=p_submission
   and case_revision=p_case_revision) then raise exception 'Scope denied' using errcode='42501';end if;
 end if;
 select * into a from tw_identity.storage_attempts_v2 where
  (p_draft is null and applicant_reservation_id=p_res) or (p_draft is not null and output_reservation_id=p_res);
 if not found then return null;end if;
 w:=tw_identity.storage_multipart_work_v2(p_actor,p_session,a.attempt_id,p_submission,p_draft,p_res,p_case_revision,p_revision);
 -- Only the existing redacted progress contract. No provider generation,
 -- intent digests, private object ID or credentials in discovery response.
 return w->'progress';
end $f$;

-- Receipt replay is read-only and requires the original actor/session and
-- original request revision plus current editable canonical revision.
-- Never grant access based solely on a historical receipt. No readback,
-- new spend, claim, commit, quota release or provider I/O on a replay.
create function tw_identity.storage_receipt_v2(
 p_actor uuid,p_session uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,
 p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text
) returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; d tw_identity.approval_output_drafts%rowtype;
 slot uuid; v jsonb; canonical_id uuid;
begin
 if p_actor is null or p_session is null or p_submission is null or p_res is null or p_revision is null
 or p_revision not between 1 and 2147483646 or p_kind is null or p_kind not in ('single','multipart')
 or tw_identity.actor() is distinct from p_actor
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from p_session::text
 or (p_kind='single' and (p_attempt is not null or p_bytes is null or p_bytes not between 1 and 10485760 or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$'))
 or (p_kind='multipart' and (p_attempt is null or p_bytes is not null or p_sha256 is not null or p_case_revision is null))
 or (p_draft is null and p_case_revision is distinct from p_revision)
 or (p_case_revision is not null and p_case_revision<1)
 then raise exception 'Receipt scope denied' using errcode='42501';end if;
 perform tw_identity.storage_lock_budget_v2();
 if p_kind='multipart' then
  perform tw_identity.require_multipart_ledger();
  perform 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled for share;
  if not found then raise exception 'Multipart receipt unavailable' using errcode='42501';end if;
 end if;
 select * into a from tw_identity.storage_attempts_v2 where
  (p_draft is null and applicant_reservation_id=p_res) or (p_draft is not null and output_reservation_id=p_res);
 if not found then
  -- Null only after current authorization of the exact original scope.
  if p_kind='multipart' then raise exception 'Receipt scope denied' using errcode='42501';end if;
  if p_draft is null then
   r:=tw_identity.attachment_transfer_context(p_res,p_revision);
   if r.submission_id is distinct from p_submission or r.applicant_id is distinct from p_actor
   or (r.expected_bytes,r.expected_sha256) is distinct from (p_bytes,p_sha256) then raise exception 'Receipt scope denied' using errcode='42501';end if;
  else
   perform tw_identity.require_staff_output_transfer();
   perform tw_identity.require_output_draft_scope(p_submission,p_draft);
   o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
   if (o.expected_bytes,o.expected_sha256) is distinct from (p_bytes,p_sha256) then raise exception 'Receipt scope denied' using errcode='42501';end if;
   if p_case_revision is not null and not exists(select 1 from tw_identity.approval_output_drafts
    where id=p_draft and submission_id=p_submission and case_revision=p_case_revision) then raise exception 'Receipt scope denied' using errcode='42501';end if;
  end if;
  return null;
 end if;
 if a.actor_id is distinct from p_actor or a.session_id is distinct from p_session or a.submission_id is distinct from p_submission
 or a.output_draft_id is distinct from p_draft or a.draft_revision is distinct from p_revision or a.transfer_kind is distinct from p_kind
 or (p_case_revision is not null and coalesce(a.case_revision,a.draft_revision) is distinct from p_case_revision)
 or (p_kind='multipart' and a.attempt_id is distinct from p_attempt)
 or (p_kind='single' and (a.expected_bytes,a.expected_sha256) is distinct from (p_bytes,p_sha256))
 or a.recovery_frozen_at is not null or a.cleaned_at is not null or a.expires_at<=clock_timestamp()
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Receipt scope denied' using errcode='42501';end if;
 if a.published_at is null then
  -- For single upload, an existing unpublished attempt is never a new
  -- claim opportunity. Multipart commit may proceed only via its existing
  -- live work and readback checks; this lookup grants no mutation.
  if p_kind='single' then raise exception 'Single transfer unresolved' using errcode='40001';end if;
  perform tw_identity.storage_multipart_live_v2(p_actor,p_session,a.attempt_id);
  return null;
 end if;
 if a.phase<>'stored' or a.generation is null or a.publication_receipt is null
 or (p_kind='multipart' and a.generation is distinct from a.provider_session)
 or exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and (state<>'acknowledged' or result_digest is null))
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id)<>case when p_kind='single' then 1 else a.part_count+2 end
 then raise exception 'Receipt inconsistent' using errcode='40001';end if;
 if p_draft is null then
  r:=tw_identity.attachment_transfer_context(p_res,p_revision+1);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=p_res for update;
  if r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or r.released_at is not null or r.cleanup_requested_at is not null
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'committed'
   or t.generation is distinct from a.generation or t.committed_at is null
   then raise exception 'Receipt inconsistent' using errcode='40001';end if;
  -- Legacy commit uses separate timestamps; identity and the committed
  -- attempt state, not timestamp equality, bind the canonical row.
  select id into strict canonical_id from tw_identity.committed_attachments where reservation_id=r.id and committed_at is not null;
  slot:=r.slot_id;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(p_submission,p_draft);
  o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision+1);
  select * into strict d from tw_identity.approval_output_drafts where id=p_draft;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or d.author_id is distinct from a.actor_id or o.released_at is not null or o.cleanup_requested_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is null or o.attachment_id is null
   then raise exception 'Receipt inconsistent' using errcode='40001';end if;
  canonical_id:=o.attachment_id;slot:=o.slot_id;
 end if;
 v:=jsonb_build_object('attachmentId',canonical_id,'submissionId',a.submission_id,'slotId',slot,
 'revision',a.draft_revision+1,'bytes',a.expected_bytes,'mime',a.expected_mime)
 ||case when p_draft is null then '{}'::jsonb else jsonb_build_object('draftId',p_draft) end;
 if v is distinct from a.publication_receipt or a.expires_at<=clock_timestamp()
 then raise exception 'Receipt inconsistent' using errcode='40001';end if;
 return v;
end $f$;

-- Same fixed transfer-machine and live actor/manifest boundary as claim.
create function tw_attachment_http_private.multipart_discover_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_discover_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function tw_attachment_http_private.receipt_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_receipt_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function public.tw_attachment_http_v2_multipart_discover(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_discover_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;
create function public.tw_attachment_http_v2_receipt(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.receipt_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256) $f$;
revoke all on function tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),
 tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),
 public.tw_attachment_http_v2_multipart_discover(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_receipt(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)
 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No new grants, owner assignment, automatic unknown reconciliation or
-- deletion/cleanup receipt replay. Future reviewed migration only.
-- ===== 13D9J explicit permission candidate =====
-- Existing owners are NOLOGIN and not granted to machine roles.
-- Retain original private wrapper owners and existing domain definer functions.
-- No direct canonical table write grants other than narrow row-lock privilege;
-- no raw table grants to either external machine role.
create role tw_storage_v2_registry_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema tw_identity to tw_storage_v2_registry_owner;
grant create on schema tw_identity to tw_storage_v2_registry_owner;
alter table tw_identity.storage_object_identity_v2 owner to tw_storage_v2_registry_owner;
alter function tw_identity.storage_register_object_v2() owner to tw_storage_v2_registry_owner;
revoke create on schema tw_identity from tw_storage_v2_registry_owner;
-- Registry owner only writes through exact trigger. No machine role can
-- mutate or read registry directly; FK enforces exact identity.
revoke all on table tw_identity.storage_object_identity_v2 from public,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner;

-- Reset all v2 function grants before explicit assignment (including
-- platform default grants to authenticator and supabase_auth_admin).
revoke all on function tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_observe_v2(uuid,uuid,text,text,text),
 tw_identity.storage_mark_unknown_v2(uuid,uuid,text),
 tw_identity.storage_lock_budget_v2(),
 tw_identity.storage_check_budget_v2(uuid,bigint,integer),
 tw_identity.storage_claim_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text),
 tw_identity.storage_authorized_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_register_object_v2(),
 tw_identity.storage_single_record_v2(uuid,uuid,text,text,text),
 tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text),
 tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 public.tw_attachment_http_v2_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text),
 public.tw_attachment_http_v2_observe_single(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_unknown_single(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_publish_single(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 tw_identity.storage_multipart_live_v2(uuid,uuid,uuid),
 tw_identity.storage_multipart_parts_v2(uuid),
 tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text),
 tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text),
 tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 public.tw_attachment_http_v2_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_multipart_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 public.tw_attachment_http_v2_multipart_observe(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_multipart_unknown(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_multipart_publish(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 tw_identity.storage_freeze_dispatch_v2(),
 tw_identity.storage_freeze_attempt_v2(),
 tw_identity.storage_recovery_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean),
 tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb),
 tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text),
 tw_attachment_http_private.recovery_spend_delete_v2(uuid,uuid,uuid,uuid,jsonb,text,bigint),
 tw_attachment_http_private.recovery_finish_delete_v2(uuid,uuid,uuid,uuid,jsonb,text,text),
 public.tw_attachment_http_v2_recovery_open(uuid,uuid,uuid,uuid,jsonb),
 public.tw_attachment_http_v2_recovery_observe(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text),
 public.tw_attachment_http_v2_recovery_spend_delete(uuid,uuid,uuid,uuid,jsonb,text,bigint),
 public.tw_attachment_http_v2_recovery_finish_delete(uuid,uuid,uuid,uuid,jsonb,text,text),
 tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),
 tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),
 public.tw_attachment_http_v2_multipart_discover(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_receipt(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text) from public,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

grant create on schema tw_attachment_http_private to tw_attachment_http_owner,tw_attachment_http_cleanup_owner;
alter function tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb) owner to tw_attachment_http_cleanup_owner;
alter function tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text) owner to tw_attachment_http_cleanup_owner;
alter function tw_attachment_http_private.recovery_spend_delete_v2(uuid,uuid,uuid,uuid,jsonb,text,bigint) owner to tw_attachment_http_cleanup_owner;
alter function tw_attachment_http_private.recovery_finish_delete_v2(uuid,uuid,uuid,uuid,jsonb,text,text) owner to tw_attachment_http_cleanup_owner;
revoke create on schema tw_attachment_http_private from tw_attachment_http_owner,tw_attachment_http_cleanup_owner;

-- Explicit operation-state table permissions. No DELETE/TRUNCATE grants,
-- no UPDATE of immutable attempt fields, no budget writes other than the
-- minimum column privilege PostgreSQL requires for FOR UPDATE row locks.
revoke all on table tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,tw_identity.storage_attempt_budget_v2,
 tw_identity.storage_destination_budget_v2,tw_identity.storage_recovery_jobs_v2
 from public,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner;
grant select,insert on tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2 to tw_attachment_http_owner;
grant update(phase,generation,provider_session,published_at,publication_receipt) on tw_identity.storage_attempts_v2 to tw_attachment_http_owner;
grant update(state,observed_at,result_digest) on tw_identity.storage_dispatch_v2 to tw_attachment_http_owner;
grant select on tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2 to tw_attachment_http_owner;
grant update(singleton) on tw_identity.storage_attempt_budget_v2 to tw_attachment_http_owner,tw_attachment_http_cleanup_owner;
grant update(destination_id) on tw_identity.storage_destination_budget_v2 to tw_attachment_http_owner;
grant select on tw_identity.storage_attempt_budget_v2,tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,tw_identity.storage_recovery_jobs_v2 to tw_attachment_http_cleanup_owner;
grant update(recovery_frozen_at) on tw_identity.storage_attempts_v2 to tw_attachment_http_cleanup_owner;
grant update(assertion_id,opened_at,cleanup_key,evidence,completed_at) on tw_identity.storage_recovery_jobs_v2 to tw_attachment_http_cleanup_owner;
-- No cleaned_at, terminal evidence, deletion-spend or physical-release
-- permission for inspection-only cleanup owner.
create policy storage_v2_transfer_attempt_select on tw_identity.storage_attempts_v2 for select to tw_attachment_http_owner using (true);
create policy storage_v2_transfer_attempt_insert on tw_identity.storage_attempts_v2 for insert to tw_attachment_http_owner with check (published_at is null and recovery_frozen_at is null and cleaned_at is null);
create policy storage_v2_transfer_attempt_update on tw_identity.storage_attempts_v2 for update to tw_attachment_http_owner using (recovery_frozen_at is null and cleaned_at is null) with check (recovery_frozen_at is null and cleaned_at is null);
create policy storage_v2_transfer_dispatch_select on tw_identity.storage_dispatch_v2 for select to tw_attachment_http_owner using (true);
create policy storage_v2_transfer_dispatch_insert on tw_identity.storage_dispatch_v2 for insert to tw_attachment_http_owner with check (state='spent');
create policy storage_v2_transfer_dispatch_update on tw_identity.storage_dispatch_v2 for update to tw_attachment_http_owner using (state='spent') with check (state in ('acknowledged','unknown'));
create policy storage_v2_budget_select on tw_identity.storage_attempt_budget_v2 for select to tw_attachment_http_owner,tw_attachment_http_cleanup_owner using (true);
create policy storage_v2_budget_lock on tw_identity.storage_attempt_budget_v2 for update to tw_attachment_http_owner,tw_attachment_http_cleanup_owner using (true) with check (false);
create policy storage_v2_destination_select on tw_identity.storage_destination_budget_v2 for select to tw_attachment_http_owner using (true);
create policy storage_v2_destination_lock on tw_identity.storage_destination_budget_v2 for update to tw_attachment_http_owner using (true) with check (false);
create policy storage_v2_cleanup_attempt_select on tw_identity.storage_attempts_v2 for select to tw_attachment_http_cleanup_owner using (true);
create policy storage_v2_cleanup_attempt_freeze on tw_identity.storage_attempts_v2 for update to tw_attachment_http_cleanup_owner using (recovery_frozen_at is null and published_at is null and cleaned_at is null) with check (published_at is null and cleaned_at is null);
create policy storage_v2_cleanup_dispatch_select on tw_identity.storage_dispatch_v2 for select to tw_attachment_http_cleanup_owner using (true);
create policy storage_v2_cleanup_job_select on tw_identity.storage_recovery_jobs_v2 for select to tw_attachment_http_cleanup_owner using (action='inspect');
create policy storage_v2_cleanup_job_update on tw_identity.storage_recovery_jobs_v2 for update to tw_attachment_http_cleanup_owner using (action='inspect' and completed_at is null) with check (action='inspect' and deletion_spent_at is null);

-- Internal invoker functions only; do not grant to external machine roles.
grant execute on function tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_observe_v2(uuid,uuid,text,text,text),
 tw_identity.storage_mark_unknown_v2(uuid,uuid,text),
 tw_identity.storage_lock_budget_v2(),
 tw_identity.storage_check_budget_v2(uuid,bigint,integer),
 tw_identity.storage_claim_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text),
 tw_identity.storage_authorized_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_single_record_v2(uuid,uuid,text,text,text),
 tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_identity.storage_multipart_live_v2(uuid,uuid,uuid),
 tw_identity.storage_multipart_parts_v2(uuid),
 tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text),
 tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text) to tw_attachment_http_owner;
grant execute on function tw_identity.storage_lock_budget_v2(),
 tw_identity.storage_recovery_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean) to tw_attachment_http_cleanup_owner;
-- Existing canonical helpers: grant only exact named functions and reads
-- required by the v2 owner; no direct write of canonical domain data.
grant execute on function tw_identity.attachment_transfer_context(uuid,integer),tw_identity.output_transfer_context(uuid,uuid,integer),
 tw_identity.claim_attachment_transfer(uuid,integer),tw_identity.require_output_draft_scope(uuid,uuid),
 tw_identity.destination_charged_bytes(uuid),tw_identity.require_multipart_ledger() to tw_attachment_http_owner;
grant select on tw_identity.attachment_reservations,tw_identity.approval_output_reservations,tw_identity.approval_output_drafts,
 tw_identity.attachment_transfer_attempts,tw_identity.committed_attachments to tw_attachment_http_owner;
grant select(id,object_id,applicant_reservation_id,output_reservation_id) on tw_identity.multipart_upload_sessions to tw_attachment_http_owner;
grant select(id,quota_bytes,enabled,verified_at) on tw_identity.attachment_destinations to tw_attachment_http_owner;
grant select(multipart_commit_enabled) on tw_identity.data_intake_gate to tw_attachment_http_owner;
-- Row-lock privileges (not business-field mutation). Existing RLS on these
-- canonical relations must support exact owner-only selection/row locks.
-- Do not globally bypass RLS. No new permissive canonical policies here:
-- their actual predicates/owner must be reviewed in the earlier D2 migration.
grant update(id) on tw_identity.attachment_reservations,tw_identity.approval_output_reservations,tw_identity.attachment_destinations to tw_attachment_http_owner;
grant update(reservation_id) on tw_identity.attachment_transfer_attempts to tw_attachment_http_owner;
grant update(singleton) on tw_identity.data_intake_gate to tw_attachment_http_owner;
grant usage on schema auth to tw_attachment_http_cleanup_owner;
grant select(id,state) on tw_identity.principals to tw_attachment_http_cleanup_owner;
grant select(id,deleted_at,email_confirmed_at,is_anonymous,banned_until) on auth.users to tw_attachment_http_cleanup_owner;
grant select(id,user_id,not_after) on auth.sessions to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.physical_binding_matches(uuid,text,text) to tw_attachment_http_cleanup_owner;

-- Candidate role-level endpoint permissions. These are inside the
-- unconditional interlock/rollback, not applied. Authenticator membership
-- and auth hook/issuer enablement remain withheld. No destructive grants.
grant usage on schema tw_attachment_http_private to tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function public.tw_attachment_http_v2_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 public.tw_attachment_http_v2_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text),
 public.tw_attachment_http_v2_observe_single(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_unknown_single(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_publish_single(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_multipart_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 public.tw_attachment_http_v2_multipart_observe(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_multipart_unknown(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_multipart_publish(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_multipart_discover(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_receipt(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text) to tw_attachment_http_transfer;
grant execute on function tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text),
 tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text),
 tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text) to tw_attachment_http_transfer;
grant execute on function public.tw_attachment_http_v2_recovery_open(uuid,uuid,uuid,uuid,jsonb),
 public.tw_attachment_http_v2_recovery_observe(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text) to tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb),
 tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text) to tw_attachment_http_cleanup;
-- No grant to destructive public or private wrappers; those also have
-- unconditional runtime denial even if a future accidental grant occurs.

-- Catalog ACL assertions are part of future migration execution only.
-- Exact v2 public/private RPC inventory, no external table/function owner
-- access, no cross-purpose execution or role inheritance. The legacy
-- inventory and canonical lower-level paths require separate full review.
do $acl$
declare f record; r text; allow_transfer boolean; allow_cleanup boolean;
begin
 for f in select p.oid,n.nspname,p.proname,p.proowner,p.prosecdef
  from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
  where p.oid=any(array[
   'tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text)'::regprocedure::oid,
   'tw_identity.storage_observe_v2(uuid,uuid,text,text,text)'::regprocedure::oid,
   'tw_identity.storage_mark_unknown_v2(uuid,uuid,text)'::regprocedure::oid,
   'tw_identity.storage_lock_budget_v2()'::regprocedure::oid,
   'tw_identity.storage_check_budget_v2(uuid,bigint,integer)'::regprocedure::oid,
   'tw_identity.storage_claim_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text)'::regprocedure::oid,
   'tw_identity.storage_authorized_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text)'::regprocedure::oid,
   'tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text)'::regprocedure::oid,
   'tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text)'::regprocedure::oid,
   'tw_identity.storage_register_object_v2()'::regprocedure::oid,
   'tw_identity.storage_single_record_v2(uuid,uuid,text,text,text)'::regprocedure::oid,
   'tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text)'::regprocedure::oid,
   'tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text)'::regprocedure::oid,
   'tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text)'::regprocedure::oid,
   'tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_observe_single(jsonb,uuid,uuid,text,text,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_unknown_single(jsonb,uuid,uuid,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_publish_single(uuid,uuid,jsonb,uuid,text,bigint,text,text)'::regprocedure::oid,
   'tw_identity.storage_multipart_live_v2(uuid,uuid,uuid)'::regprocedure::oid,
   'tw_identity.storage_multipart_parts_v2(uuid)'::regprocedure::oid,
   'tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer)'::regprocedure::oid,
   'tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)'::regprocedure::oid,
   'tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text)'::regprocedure::oid,
   'tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text)'::regprocedure::oid,
   'tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text)'::regprocedure::oid,
   'tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text)'::regprocedure::oid,
   'tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text)'::regprocedure::oid,
   'tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer)'::regprocedure::oid,
   'tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)'::regprocedure::oid,
   'public.tw_attachment_http_v2_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer)'::regprocedure::oid,
   'public.tw_attachment_http_v2_multipart_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)'::regprocedure::oid,
   'public.tw_attachment_http_v2_multipart_observe(jsonb,uuid,uuid,text,text,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_multipart_unknown(jsonb,uuid,uuid,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_multipart_publish(uuid,uuid,jsonb,uuid,text,bigint,text,text)'::regprocedure::oid,
   'tw_identity.storage_freeze_dispatch_v2()'::regprocedure::oid,
   'tw_identity.storage_freeze_attempt_v2()'::regprocedure::oid,
   'tw_identity.storage_recovery_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean)'::regprocedure::oid,
   'tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb)'::regprocedure::oid,
   'tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text)'::regprocedure::oid,
   'tw_attachment_http_private.recovery_spend_delete_v2(uuid,uuid,uuid,uuid,jsonb,text,bigint)'::regprocedure::oid,
   'tw_attachment_http_private.recovery_finish_delete_v2(uuid,uuid,uuid,uuid,jsonb,text,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_recovery_open(uuid,uuid,uuid,uuid,jsonb)'::regprocedure::oid,
   'public.tw_attachment_http_v2_recovery_observe(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_recovery_spend_delete(uuid,uuid,uuid,uuid,jsonb,text,bigint)'::regprocedure::oid,
   'public.tw_attachment_http_v2_recovery_finish_delete(uuid,uuid,uuid,uuid,jsonb,text,text)'::regprocedure::oid,
   'tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer)'::regprocedure::oid,
   'tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)'::regprocedure::oid,
   'tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)'::regprocedure::oid,
   'tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)'::regprocedure::oid,
   'public.tw_attachment_http_v2_multipart_discover(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)'::regprocedure::oid,
   'public.tw_attachment_http_v2_receipt(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)'::regprocedure::oid
  ])
 loop
  allow_transfer:=f.nspname in ('public','tw_attachment_http_private') and f.proname=any(array[
   'tw_attachment_http_v2_claim','tw_attachment_http_v2_spend','tw_attachment_http_v2_observe_single','tw_attachment_http_v2_unknown_single','tw_attachment_http_v2_publish_single','tw_attachment_http_v2_multipart_work','tw_attachment_http_v2_multipart_spend','tw_attachment_http_v2_multipart_observe','tw_attachment_http_v2_multipart_unknown','tw_attachment_http_v2_multipart_publish','tw_attachment_http_v2_multipart_discover','tw_attachment_http_v2_receipt','claim_v2','spend_v2','observe_single_v2','unknown_single_v2','publish_single_v2','observe_multipart_v2','unknown_multipart_v2','publish_multipart_v2','multipart_work_v2','multipart_spend_v2','multipart_discover_v2','receipt_v2'
  ]);
  allow_cleanup:=f.nspname in ('public','tw_attachment_http_private') and f.proname=any(array[
   'tw_attachment_http_v2_recovery_open','tw_attachment_http_v2_recovery_observe','recovery_open_v2','recovery_observe_v2'
  ]);
  foreach r in array array['anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup'] loop
   if pg_catalog.has_function_privilege(r,f.oid,'EXECUTE') is distinct from
    ((r='tw_attachment_http_transfer' and allow_transfer) or (r='tw_attachment_http_cleanup' and allow_cleanup))
   then raise exception 'Unexpected v2 execution permission';end if;
  end loop;
  if f.nspname='public' and f.prosecdef then raise exception 'Public definer denied';end if;
 end loop;
 foreach r in array array['tw_attachment_http_transfer','tw_attachment_http_cleanup'] loop
  if exists(select 1 from pg_catalog.pg_roles p where p.rolname<>r and pg_catalog.pg_has_role(r,p.oid,'MEMBER')) then raise exception 'Machine role inheritance denied';end if;
  if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
   where n.nspname in ('tw_identity','tw_attachment_http_private','auth') and c.relkind in ('r','p','v','m','f') and
   (pg_catalog.has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
    or pg_catalog.has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')))
   then raise exception 'Machine raw data access denied';end if;
 end loop;
end $acl$;
-- No budget seeds, role membership, token hook activation, credentials,
-- production activation, irreversible cleanup, deletion or rollback of
-- historical identity/evidence. Keep inert until independent review.
rollback;
