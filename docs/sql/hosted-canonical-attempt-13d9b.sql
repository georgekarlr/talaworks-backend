-- 13D9B: canonical attempt/dispatch foundation, deliberately inert.
-- NOT an executable migration. Never remove the interlock in isolation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9B design draft: canonical authorization, quota and publication integration required';
end $interlock$;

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
rollback;
