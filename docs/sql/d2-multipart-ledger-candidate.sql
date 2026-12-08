-- Private, default-off ledger foundation. NO grants, provider writes, quota
-- release, expiry extension, finish/commit wrapper or production activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled) then raise exception 'D2 multipart ledger requires all nineteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 multipart ledger requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relname in ('multipart_upload_sessions','multipart_upload_parts')) or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and (p.proname like 'multipart_%' or p.proname='require_multipart_ledger')) or exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name in ('multipart_sessions_enabled','multipart_cleanup_enabled')) then raise exception 'D2 multipart ledger objects already exist';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.data_submissions'::regclass,'tw_identity.attachment_destinations'::regclass,'tw_identity.principals'::regclass) and relrowsecurity)<>7 then raise exception 'D2 multipart ledger prerequisite RLS invalid';end if;
 -- Preserve the deployed transport limit; the ledger's wider geometry is not new admission capacity.
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart ledger reservation size boundary changed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite cleanup allowlist invalid';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column multipart_sessions_enabled boolean not null default false;
alter table tw_identity.data_intake_gate add column multipart_cleanup_enabled boolean not null default false;

create table tw_identity.multipart_upload_sessions(
 id uuid primary key default gen_random_uuid(),
 applicant_reservation_id uuid unique references tw_identity.attachment_reservations(id),
 output_reservation_id uuid unique references tw_identity.approval_output_reservations(id),
 output_draft_id uuid references tw_identity.approval_output_drafts(id),
 submission_id uuid not null references tw_identity.data_submissions(id),
 actor_id uuid not null references tw_identity.principals(id),
 destination_id uuid not null references tw_identity.attachment_destinations(id),
 binding_mode text not null check(binding_mode in ('talaworks_managed','byos')),
 binding_fingerprint text not null check(binding_fingerprint ~ '^[a-f0-9]{64}$'),
 object_id uuid not null unique,transfer_attempt_id uuid not null unique,
 case_revision integer not null check(case_revision>0),draft_revision integer not null check(draft_revision>0),
 expected_bytes bigint not null check(expected_bytes between 5000001 and 10000000000000),
 expected_sha256 text not null check(expected_sha256 ~ '^[a-f0-9]{64}$'),
 expected_mime text not null check(expected_mime in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain')),
 part_bytes bigint not null check(part_bytes between 5000000 and 5000000000),
 part_count integer not null check(part_count between 2 and 10000),
 confirmed_parts integer not null default 0 check(confirmed_parts>=0),
 state text not null default 'start_pending' check(state in ('start_pending','uploading','finalize_pending')),
 provider_file_id text check(char_length(provider_file_id) between 1 and 512 and provider_file_id ~ '^[A-Za-z0-9._-]+,
 created_at timestamptz not null default clock_timestamp(),expires_at timestamptz not null,
 unique(destination_id,provider_file_id),
 check((applicant_reservation_id is not null and output_reservation_id is null and output_draft_id is null and case_revision=draft_revision) or
       (applicant_reservation_id is null and output_reservation_id is not null and output_draft_id is not null)),
 check(part_count=(expected_bytes+part_bytes-1)/part_bytes),
 check(confirmed_parts<=part_count),
 check((state='start_pending' and provider_file_id is null and confirmed_parts=0) or
       (state='uploading' and provider_file_id is not null) or
       (state='finalize_pending' and provider_file_id is not null and confirmed_parts=part_count))
);
create table tw_identity.multipart_upload_parts(
 session_id uuid not null references tw_identity.multipart_upload_sessions(id),
 part_number integer not null check(part_number between 1 and 10000),
 part_attempt_id uuid not null unique default gen_random_uuid(),
 byte_offset bigint not null check(byte_offset>=0),byte_length bigint not null check(byte_length between 1 and 5000000000),
 sha1 text not null check(sha1 ~ '^[a-f0-9]{40}$'),sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'),
 claimed_at timestamptz not null default clock_timestamp(),confirmed_at timestamptz,
 primary key(session_id,part_number)
);
create unique index multipart_one_pending_part on tw_identity.multipart_upload_parts(session_id) where confirmed_at is null;
alter table tw_identity.multipart_upload_sessions enable row level security;
alter table tw_identity.multipart_upload_parts enable row level security;
revoke all on tw_identity.multipart_upload_sessions,tw_identity.multipart_upload_parts from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

create function tw_identity.require_multipart_ledger() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_sessions_enabled and multipart_cleanup_enabled and attachment_cleanup_enabled for share;
 if not found then raise exception 'Multipart unavailable' using errcode='42501';end if;
end $$;
-- Bounded summary; no provider ID, reservation coordinates, hash or filename.
create function tw_identity.multipart_progress(s tw_identity.multipart_upload_sessions) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('sessionId',s.id,'bytes',s.expected_bytes,'partBytes',s.part_bytes,'partCount',s.part_count,
 'state',s.state,'confirmedParts',s.confirmed_parts,'confirmedBytes',least(s.expected_bytes,s.confirmed_parts::bigint*s.part_bytes),
 'pendingPart',(select p.part_number from tw_identity.multipart_upload_parts p where p.session_id=s.id and p.confirmed_at is null))
$$;

-- Parent/reservation/destination locks precede the ledger lock. Pin identity,
-- revision, physical binding and the existing single-use transfer attempt.
create function tw_identity.multipart_context(p_session uuid) returns tw_identity.multipart_upload_sessions
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;r tw_identity.attachment_reservations%rowtype;
 o tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;t tw_identity.attachment_transfer_attempts%rowtype;
begin
 perform tw_identity.require_multipart_ledger();
 select * into s from tw_identity.multipart_upload_sessions where id=p_session and actor_id=tw_identity.actor();
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 if s.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(s.applicant_reservation_id,s.draft_revision);
  select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if not found or t.attempt_id is distinct from s.transfer_attempt_id or t.draft_revision<>s.draft_revision or t.state<>'claimed'
   or r.submission_id<>s.submission_id or r.destination_id<>s.destination_id or r.object_id<>s.object_id
   or r.expected_bytes<>s.expected_bytes or r.expected_sha256<>s.expected_sha256 or r.expected_mime<>s.expected_mime or r.expires_at<>s.expires_at then raise exception 'Multipart scope changed' using errcode='40001';end if;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and staff_output_transfers_enabled and staff_output_cleanup_worker_enabled) then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
  o:=tw_identity.output_transfer_context(s.output_draft_id,s.output_reservation_id,s.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=s.output_draft_id;
  if d.submission_id<>s.submission_id or d.case_revision<>s.case_revision or o.attempt_id is distinct from s.transfer_attempt_id or o.claim_revision is distinct from s.draft_revision or o.generation is not null
   or o.destination_id<>s.destination_id or o.object_id<>s.object_id or o.expected_bytes<>s.expected_bytes or o.expected_sha256<>s.expected_sha256 or o.expected_mime<>s.expected_mime or o.expires_at<>s.expires_at then raise exception 'Multipart scope changed' using errcode='40001';end if;
 end if;
 if not tw_identity.physical_binding_matches(s.destination_id,s.binding_mode,s.binding_fingerprint) or not exists(
  select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m
  where m->>'destinationId'=s.destination_id::text and m->>'mode'=s.binding_mode and m->>'fingerprint'=s.binding_fingerprint
 ) then raise exception 'Multipart binding changed' using errcode='42501';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.expires_at<=clock_timestamp() then raise exception 'Multipart expired' using errcode='40001';end if;
 return s;
end $$;

-- Internal admission uses the same reservation and single-use claim as the
-- existing transfer. Reservation capacity is charged exactly once.
-- The first response alone authorizes a future provider start; replay returns
-- resume, including when start outcome is unknown. No new upload is started.
create function tw_identity.multipart_begin(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;o tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;
 s tw_identity.multipart_upload_sessions%rowtype;v jsonb;m jsonb;bytes bigint;part_size bigint;expiry timestamptz;dst uuid;
begin
 perform tw_identity.require_multipart_ledger();
 if p_submission is null or p_res is null or p_case_revision is null or p_revision is null or p_case_revision<1 or p_revision<1 then raise exception 'Invalid multipart request' using errcode='22023';end if;
 if p_draft is null then
  r:=tw_identity.attachment_transfer_context(p_res,p_revision);
  if r.submission_id<>p_submission or p_case_revision<>p_revision then raise exception 'Access denied' using errcode='42501';end if;
  bytes:=r.expected_bytes;expiry:=r.expires_at;dst:=r.destination_id;
  select * into s from tw_identity.multipart_upload_sessions where applicant_reservation_id=p_res;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and staff_output_transfers_enabled and staff_output_cleanup_worker_enabled) then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
  o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=p_draft;
  if d.submission_id<>p_submission or d.case_revision<>p_case_revision then raise exception 'Access denied' using errcode='42501';end if;
  bytes:=o.expected_bytes;expiry:=o.expires_at;dst:=o.destination_id;
  select * into s from tw_identity.multipart_upload_sessions where output_reservation_id=p_res;
 end if;
 if s.id is not null then
  s:=tw_identity.multipart_context(s.id);
  return jsonb_build_object('action','resume','progress',tw_identity.multipart_progress(s));
 end if;
 -- Use the same deterministic geometry as the TypeScript planner.
 if bytes not between 5000001 and 10000000000000 then raise exception 'Invalid multipart size' using errcode='22023';end if;
 part_size:=least(bytes-1,greatest(8388608::bigint,(bytes+9999)/10000));
 select x into strict m from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) x where x->>'destinationId'=dst::text;
 if not tw_identity.physical_binding_matches(dst,m->>'mode',m->>'fingerprint') then raise exception 'Invalid binding' using errcode='42501';end if;
 if p_draft is null then v:=tw_identity.claim_attachment_transfer(p_res,p_revision);
 else v:=tw_identity.claim_output_attachment(p_draft,p_res,p_revision);end if;
 insert into tw_identity.multipart_upload_sessions(applicant_reservation_id,output_reservation_id,output_draft_id,submission_id,actor_id,destination_id,binding_mode,binding_fingerprint,object_id,transfer_attempt_id,case_revision,draft_revision,expected_bytes,expected_sha256,expected_mime,part_bytes,part_count,expires_at)
 values(case when p_draft is null then p_res end,case when p_draft is not null then p_res end,p_draft,p_submission,tw_identity.actor(),dst,m->>'mode',m->>'fingerprint',(v->>'objectId')::uuid,(v->>'attemptId')::uuid,p_case_revision,p_revision,bytes,v->>'expectedSha256',v->>'expectedMime',part_size,((bytes+part_size-1)/part_size)::integer,expiry)
 returning * into s;
 return jsonb_build_object('action','start','progress',tw_identity.multipart_progress(s));
end $$;

-- Evidence markers are owner-only internal functions. A future narrow service
-- wrapper must authenticate the restricted runtime and validate exact provider
-- evidence, including after actor revocation. Never expose these to browsers.
create function tw_identity.multipart_record_started(p_session uuid,p_provider_id text) returns void
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 if p_provider_id is null or (char_length(p_provider_id) not between 1 and 512 or p_provider_id !~ '^[A-Za-z0-9._-]+ then raise exception 'Invalid provider evidence' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.provider_file_id is not null then
  if s.provider_file_id<>p_provider_id then raise exception 'Provider identity changed' using errcode='40001';end if;
  return;
 end if;
 if s.state<>'start_pending' then raise exception 'Invalid multipart state' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set provider_file_id=p_provider_id,state='uploading' where id=p_session;
end $$;

create function tw_identity.multipart_claim_part(p_session uuid,p_number integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;off bigint;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.state<>'uploading' then raise exception 'Multipart not writable' using errcode='40001';end if;
 if p_number is null or p_number not between 1 and s.part_count or p_sha1 is null or p_sha1 !~ '^[a-f0-9]{40}$' or p_sha256 is null or p_sha256 !~ '^[a-f0-9]{64}$' then raise exception 'Invalid part intent' using errcode='22023';end if;
 off:=(p_number-1)::bigint*s.part_bytes;
 if p_offset is distinct from off or p_bytes is distinct from least(s.part_bytes,s.expected_bytes-off) then raise exception 'Invalid part geometry' using errcode='22023';end if;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
 if found then
  if p.byte_offset<>p_offset or p.byte_length<>p_bytes or p.sha1<>p_sha1 or p.sha256<>p_sha256 then raise exception 'Part intent changed' using errcode='40001';end if;
  return jsonb_build_object('action',case when p.confirmed_at is null then 'reconcile' else 'confirmed' end,'partAttemptId',p.part_attempt_id,'progress',tw_identity.multipart_progress(s));
 end if;
 if p_number<>s.confirmed_parts+1 then raise exception 'Part order conflict' using errcode='40001';end if;
 insert into tw_identity.multipart_upload_parts(session_id,part_number,byte_offset,byte_length,sha1,sha256) values(s.id,p_number,p_offset,p_bytes,p_sha1,p_sha256) returning * into p;
 return jsonb_build_object('action','write','partAttemptId',p.part_attempt_id,'progress',tw_identity.multipart_progress(s));
end $$;

create function tw_identity.multipart_confirm_part(p_session uuid,p_attempt uuid,p_provider_id text,p_number integer,p_bytes bigint,p_sha1 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
 if not found or s.provider_file_id is null or s.provider_file_id is distinct from p_provider_id or p.part_attempt_id is distinct from p_attempt or p.byte_length is distinct from p_bytes or p.sha1 is distinct from p_sha1 then raise exception 'Part evidence mismatch' using errcode='42501';end if;
 if p.confirmed_at is not null then return tw_identity.multipart_progress(s);end if;
 if s.state<>'uploading' or p_number<>s.confirmed_parts+1 then raise exception 'Part confirmation conflict' using errcode='40001';end if;
 update tw_identity.multipart_upload_parts set confirmed_at=clock_timestamp() where session_id=s.id and part_number=p_number;
 update tw_identity.multipart_upload_sessions set confirmed_parts=confirmed_parts+1 where id=s.id returning * into s;
 return tw_identity.multipart_progress(s);
end $$;

create function tw_identity.multipart_status(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin return tw_identity.multipart_progress(tw_identity.multipart_context(p_session));end $$;
-- Private finish authorization only. No provider completion or canonical
-- attachment commit is implemented. Repeat calls never authorize another finish.
create function tw_identity.multipart_begin_finalize(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;hashes jsonb;n bigint;total numeric;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.state='finalize_pending' then return jsonb_build_object('action','reconcile','progress',tw_identity.multipart_progress(s));end if;
 if s.state<>'uploading' or s.confirmed_parts<>s.part_count then raise exception 'Parts incomplete' using errcode='40001';end if;
 select count(*),coalesce(sum(byte_length),0),jsonb_agg(sha1 order by part_number) into n,total,hashes from tw_identity.multipart_upload_parts
 where session_id=s.id and confirmed_at is not null;
 if n<>s.part_count or total<>s.expected_bytes then raise exception 'Part ledger incomplete' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set state='finalize_pending' where id=s.id returning * into s;
 return jsonb_build_object('action','finish','partSha1Array',hashes,'progress',tw_identity.multipart_progress(s));
end $$;
revoke all on function tw_identity.require_multipart_ledger(),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_context(uuid),tw_identity.multipart_begin(uuid,uuid,uuid,integer,integer),tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_claim_part(uuid,integer,bigint,bigint,text,text),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text),tw_identity.multipart_status(uuid),tw_identity.multipart_begin_finalize(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No operational grants. Evidence markers remain owner-only.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on table tw_identity.multipart_upload_sessions,tw_identity.multipart_upload_parts from service_role';
  execute 'revoke all on function tw_identity.require_multipart_ledger(),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_context(uuid),tw_identity.multipart_begin(uuid,uuid,uuid,integer,integer),tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_claim_part(uuid,integer,bigint,bigint,text,text),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text),tw_identity.multipart_status(uuid),tw_identity.multipart_begin_finalize(uuid) from service_role';
 end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass) and relrowsecurity)<>2 then raise exception 'D2 multipart ledger RLS invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart ledger pending part index invalid';end if;
 if exists(select 1 from pg_constraint where conrelid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass) and not convalidated) then raise exception 'D2 multipart ledger unvalidated constraint';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_progress' and p.provolatile='s') or (p.proname<>'multipart_progress' and p.provolatile='v')))<>9 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize')) then raise exception 'D2 multipart ledger function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart ledger public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart ledger function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart ledger private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart ledger Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart ledger requires all twenty-one gates disabled';end if;
 if (select count(*) from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name in ('multipart_sessions_enabled','multipart_cleanup_enabled') and data_type='boolean' and is_nullable='NO' and column_default='false')<>2 then raise exception 'D2 multipart ledger defaults invalid';end if;
 -- No fixtures or provider operations. Test guard and invalid evidence only.
 begin
  perform tw_identity.require_multipart_ledger();
  raise exception 'D2 multipart ledger disabled guard accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_begin(null,null,null,1,1);
  raise exception 'D2 multipart ledger disabled begin accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_status(null::uuid);
  raise exception 'D2 multipart ledger disabled status accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_started(null::uuid,null::text);
  raise exception 'D2 multipart ledger invalid evidence accepted';
 exception when invalid_parameter_value then
  if SQLERRM<>'Invalid provider evidence' then raise;end if;
 end;
end $guard$;
commit;
),
 created_at timestamptz not null default clock_timestamp(),expires_at timestamptz not null,
 unique(destination_id,provider_file_id),
 check((applicant_reservation_id is not null and output_reservation_id is null and output_draft_id is null and case_revision=draft_revision) or
       (applicant_reservation_id is null and output_reservation_id is not null and output_draft_id is not null)),
 check(part_count=(expected_bytes+part_bytes-1)/part_bytes),
 check(confirmed_parts<=part_count),
 check((state='start_pending' and provider_file_id is null and confirmed_parts=0) or
       (state='uploading' and provider_file_id is not null) or
       (state='finalize_pending' and provider_file_id is not null and confirmed_parts=part_count))
);
create table tw_identity.multipart_upload_parts(
 session_id uuid not null references tw_identity.multipart_upload_sessions(id),
 part_number integer not null check(part_number between 1 and 10000),
 part_attempt_id uuid not null unique default gen_random_uuid(),
 byte_offset bigint not null check(byte_offset>=0),byte_length bigint not null check(byte_length between 1 and 5000000000),
 sha1 text not null check(sha1 ~ '^[a-f0-9]{40}$'),sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'),
 claimed_at timestamptz not null default clock_timestamp(),confirmed_at timestamptz,
 primary key(session_id,part_number)
);
create unique index multipart_one_pending_part on tw_identity.multipart_upload_parts(session_id) where confirmed_at is null;
alter table tw_identity.multipart_upload_sessions enable row level security;
alter table tw_identity.multipart_upload_parts enable row level security;
revoke all on tw_identity.multipart_upload_sessions,tw_identity.multipart_upload_parts from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

create function tw_identity.require_multipart_ledger() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_sessions_enabled and multipart_cleanup_enabled and attachment_cleanup_enabled for share;
 if not found then raise exception 'Multipart unavailable' using errcode='42501';end if;
end $$;
-- Bounded summary; no provider ID, reservation coordinates, hash or filename.
create function tw_identity.multipart_progress(s tw_identity.multipart_upload_sessions) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('sessionId',s.id,'bytes',s.expected_bytes,'partBytes',s.part_bytes,'partCount',s.part_count,
 'state',s.state,'confirmedParts',s.confirmed_parts,'confirmedBytes',least(s.expected_bytes,s.confirmed_parts::bigint*s.part_bytes),
 'pendingPart',(select p.part_number from tw_identity.multipart_upload_parts p where p.session_id=s.id and p.confirmed_at is null))
$$;

-- Parent/reservation/destination locks precede the ledger lock. Pin identity,
-- revision, physical binding and the existing single-use transfer attempt.
create function tw_identity.multipart_context(p_session uuid) returns tw_identity.multipart_upload_sessions
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;r tw_identity.attachment_reservations%rowtype;
 o tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;t tw_identity.attachment_transfer_attempts%rowtype;
begin
 perform tw_identity.require_multipart_ledger();
 select * into s from tw_identity.multipart_upload_sessions where id=p_session and actor_id=tw_identity.actor();
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 if s.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(s.applicant_reservation_id,s.draft_revision);
  select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if not found or t.attempt_id is distinct from s.transfer_attempt_id or t.draft_revision<>s.draft_revision or t.state<>'claimed'
   or r.submission_id<>s.submission_id or r.destination_id<>s.destination_id or r.object_id<>s.object_id
   or r.expected_bytes<>s.expected_bytes or r.expected_sha256<>s.expected_sha256 or r.expected_mime<>s.expected_mime or r.expires_at<>s.expires_at then raise exception 'Multipart scope changed' using errcode='40001';end if;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and staff_output_transfers_enabled and staff_output_cleanup_worker_enabled) then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
  o:=tw_identity.output_transfer_context(s.output_draft_id,s.output_reservation_id,s.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=s.output_draft_id;
  if d.submission_id<>s.submission_id or d.case_revision<>s.case_revision or o.attempt_id is distinct from s.transfer_attempt_id or o.claim_revision is distinct from s.draft_revision or o.generation is not null
   or o.destination_id<>s.destination_id or o.object_id<>s.object_id or o.expected_bytes<>s.expected_bytes or o.expected_sha256<>s.expected_sha256 or o.expected_mime<>s.expected_mime or o.expires_at<>s.expires_at then raise exception 'Multipart scope changed' using errcode='40001';end if;
 end if;
 if not tw_identity.physical_binding_matches(s.destination_id,s.binding_mode,s.binding_fingerprint) or not exists(
  select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m
  where m->>'destinationId'=s.destination_id::text and m->>'mode'=s.binding_mode and m->>'fingerprint'=s.binding_fingerprint
 ) then raise exception 'Multipart binding changed' using errcode='42501';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.expires_at<=clock_timestamp() then raise exception 'Multipart expired' using errcode='40001';end if;
 return s;
end $$;

-- Internal admission uses the same reservation and single-use claim as the
-- existing transfer. Reservation capacity is charged exactly once.
-- The first response alone authorizes a future provider start; replay returns
-- resume, including when start outcome is unknown. No new upload is started.
create function tw_identity.multipart_begin(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;o tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;
 s tw_identity.multipart_upload_sessions%rowtype;v jsonb;m jsonb;bytes bigint;part_size bigint;expiry timestamptz;dst uuid;
begin
 perform tw_identity.require_multipart_ledger();
 if p_submission is null or p_res is null or p_case_revision is null or p_revision is null or p_case_revision<1 or p_revision<1 then raise exception 'Invalid multipart request' using errcode='22023';end if;
 if p_draft is null then
  r:=tw_identity.attachment_transfer_context(p_res,p_revision);
  if r.submission_id<>p_submission or p_case_revision<>p_revision then raise exception 'Access denied' using errcode='42501';end if;
  bytes:=r.expected_bytes;expiry:=r.expires_at;dst:=r.destination_id;
  select * into s from tw_identity.multipart_upload_sessions where applicant_reservation_id=p_res;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and staff_output_transfers_enabled and staff_output_cleanup_worker_enabled) then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
  o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=p_draft;
  if d.submission_id<>p_submission or d.case_revision<>p_case_revision then raise exception 'Access denied' using errcode='42501';end if;
  bytes:=o.expected_bytes;expiry:=o.expires_at;dst:=o.destination_id;
  select * into s from tw_identity.multipart_upload_sessions where output_reservation_id=p_res;
 end if;
 if s.id is not null then
  s:=tw_identity.multipart_context(s.id);
  return jsonb_build_object('action','resume','progress',tw_identity.multipart_progress(s));
 end if;
 -- Use the same deterministic geometry as the TypeScript planner.
 if bytes not between 5000001 and 10000000000000 then raise exception 'Invalid multipart size' using errcode='22023';end if;
 part_size:=least(bytes-1,greatest(8388608::bigint,(bytes+9999)/10000));
 select x into strict m from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) x where x->>'destinationId'=dst::text;
 if not tw_identity.physical_binding_matches(dst,m->>'mode',m->>'fingerprint') then raise exception 'Invalid binding' using errcode='42501';end if;
 if p_draft is null then v:=tw_identity.claim_attachment_transfer(p_res,p_revision);
 else v:=tw_identity.claim_output_attachment(p_draft,p_res,p_revision);end if;
 insert into tw_identity.multipart_upload_sessions(applicant_reservation_id,output_reservation_id,output_draft_id,submission_id,actor_id,destination_id,binding_mode,binding_fingerprint,object_id,transfer_attempt_id,case_revision,draft_revision,expected_bytes,expected_sha256,expected_mime,part_bytes,part_count,expires_at)
 values(case when p_draft is null then p_res end,case when p_draft is not null then p_res end,p_draft,p_submission,tw_identity.actor(),dst,m->>'mode',m->>'fingerprint',(v->>'objectId')::uuid,(v->>'attemptId')::uuid,p_case_revision,p_revision,bytes,v->>'expectedSha256',v->>'expectedMime',part_size,((bytes+part_size-1)/part_size)::integer,expiry)
 returning * into s;
 return jsonb_build_object('action','start','progress',tw_identity.multipart_progress(s));
end $$;

-- Evidence markers are owner-only internal functions. A future narrow service
-- wrapper must authenticate the restricted runtime and validate exact provider
-- evidence, including after actor revocation. Never expose these to browsers.
create function tw_identity.multipart_record_started(p_session uuid,p_provider_id text) returns void
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 if p_provider_id is null or p_provider_id !~ '^[A-Za-z0-9._-]{1,512}$' then raise exception 'Invalid provider evidence' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.provider_file_id is not null then
  if s.provider_file_id<>p_provider_id then raise exception 'Provider identity changed' using errcode='40001';end if;
  return;
 end if;
 if s.state<>'start_pending' then raise exception 'Invalid multipart state' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set provider_file_id=p_provider_id,state='uploading' where id=p_session;
end $$;

create function tw_identity.multipart_claim_part(p_session uuid,p_number integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;off bigint;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.state<>'uploading' then raise exception 'Multipart not writable' using errcode='40001';end if;
 if p_number is null or p_number not between 1 and s.part_count or p_sha1 is null or p_sha1 !~ '^[a-f0-9]{40}$' or p_sha256 is null or p_sha256 !~ '^[a-f0-9]{64}$' then raise exception 'Invalid part intent' using errcode='22023';end if;
 off:=(p_number-1)::bigint*s.part_bytes;
 if p_offset is distinct from off or p_bytes is distinct from least(s.part_bytes,s.expected_bytes-off) then raise exception 'Invalid part geometry' using errcode='22023';end if;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
 if found then
  if p.byte_offset<>p_offset or p.byte_length<>p_bytes or p.sha1<>p_sha1 or p.sha256<>p_sha256 then raise exception 'Part intent changed' using errcode='40001';end if;
  return jsonb_build_object('action',case when p.confirmed_at is null then 'reconcile' else 'confirmed' end,'partAttemptId',p.part_attempt_id,'progress',tw_identity.multipart_progress(s));
 end if;
 if p_number<>s.confirmed_parts+1 then raise exception 'Part order conflict' using errcode='40001';end if;
 insert into tw_identity.multipart_upload_parts(session_id,part_number,byte_offset,byte_length,sha1,sha256) values(s.id,p_number,p_offset,p_bytes,p_sha1,p_sha256) returning * into p;
 return jsonb_build_object('action','write','partAttemptId',p.part_attempt_id,'progress',tw_identity.multipart_progress(s));
end $$;

create function tw_identity.multipart_confirm_part(p_session uuid,p_attempt uuid,p_provider_id text,p_number integer,p_bytes bigint,p_sha1 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
 if not found or s.provider_file_id is null or s.provider_file_id is distinct from p_provider_id or p.part_attempt_id is distinct from p_attempt or p.byte_length is distinct from p_bytes or p.sha1 is distinct from p_sha1 then raise exception 'Part evidence mismatch' using errcode='42501';end if;
 if p.confirmed_at is not null then return tw_identity.multipart_progress(s);end if;
 if s.state<>'uploading' or p_number<>s.confirmed_parts+1 then raise exception 'Part confirmation conflict' using errcode='40001';end if;
 update tw_identity.multipart_upload_parts set confirmed_at=clock_timestamp() where session_id=s.id and part_number=p_number;
 update tw_identity.multipart_upload_sessions set confirmed_parts=confirmed_parts+1 where id=s.id returning * into s;
 return tw_identity.multipart_progress(s);
end $$;

create function tw_identity.multipart_status(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin return tw_identity.multipart_progress(tw_identity.multipart_context(p_session));end $$;
-- Private finish authorization only. No provider completion or canonical
-- attachment commit is implemented. Repeat calls never authorize another finish.
create function tw_identity.multipart_begin_finalize(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;hashes jsonb;n bigint;total numeric;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.state='finalize_pending' then return jsonb_build_object('action','reconcile','progress',tw_identity.multipart_progress(s));end if;
 if s.state<>'uploading' or s.confirmed_parts<>s.part_count then raise exception 'Parts incomplete' using errcode='40001';end if;
 select count(*),coalesce(sum(byte_length),0),jsonb_agg(sha1 order by part_number) into n,total,hashes from tw_identity.multipart_upload_parts
 where session_id=s.id and confirmed_at is not null;
 if n<>s.part_count or total<>s.expected_bytes then raise exception 'Part ledger incomplete' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set state='finalize_pending' where id=s.id returning * into s;
 return jsonb_build_object('action','finish','partSha1Array',hashes,'progress',tw_identity.multipart_progress(s));
end $$;
revoke all on function tw_identity.require_multipart_ledger(),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_context(uuid),tw_identity.multipart_begin(uuid,uuid,uuid,integer,integer),tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_claim_part(uuid,integer,bigint,bigint,text,text),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text),tw_identity.multipart_status(uuid),tw_identity.multipart_begin_finalize(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No operational grants. Evidence markers remain owner-only.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on table tw_identity.multipart_upload_sessions,tw_identity.multipart_upload_parts from service_role';
  execute 'revoke all on function tw_identity.require_multipart_ledger(),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_context(uuid),tw_identity.multipart_begin(uuid,uuid,uuid,integer,integer),tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_claim_part(uuid,integer,bigint,bigint,text,text),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text),tw_identity.multipart_status(uuid),tw_identity.multipart_begin_finalize(uuid) from service_role';
 end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass) and relrowsecurity)<>2 then raise exception 'D2 multipart ledger RLS invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart ledger pending part index invalid';end if;
 if exists(select 1 from pg_constraint where conrelid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass) and not convalidated) then raise exception 'D2 multipart ledger unvalidated constraint';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_progress' and p.provolatile='s') or (p.proname<>'multipart_progress' and p.provolatile='v')))<>9 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize')) then raise exception 'D2 multipart ledger function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart ledger public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart ledger function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart ledger private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart ledger Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart ledger requires all twenty-one gates disabled';end if;
 if (select count(*) from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name in ('multipart_sessions_enabled','multipart_cleanup_enabled') and data_type='boolean' and is_nullable='NO' and column_default='false')<>2 then raise exception 'D2 multipart ledger defaults invalid';end if;
 -- No fixtures or provider operations. Test guard and invalid evidence only.
 begin
  perform tw_identity.require_multipart_ledger();
  raise exception 'D2 multipart ledger disabled guard accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_begin(null,null,null,1,1);
  raise exception 'D2 multipart ledger disabled begin accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_status(null::uuid);
  raise exception 'D2 multipart ledger disabled status accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_started(null::uuid,null::text);
  raise exception 'D2 multipart ledger invalid evidence accepted';
 exception when invalid_parameter_value then
  if SQLERRM<>'Invalid provider evidence' then raise;end if;
 end;
end $guard$;
commit;
) then raise exception 'Invalid provider evidence' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.provider_file_id is not null then
  if s.provider_file_id<>p_provider_id then raise exception 'Provider identity changed' using errcode='40001';end if;
  return;
 end if;
 if s.state<>'start_pending' then raise exception 'Invalid multipart state' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set provider_file_id=p_provider_id,state='uploading' where id=p_session;
end $$;

create function tw_identity.multipart_claim_part(p_session uuid,p_number integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;off bigint;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.state<>'uploading' then raise exception 'Multipart not writable' using errcode='40001';end if;
 if p_number is null or p_number not between 1 and s.part_count or p_sha1 is null or p_sha1 !~ '^[a-f0-9]{40}$' or p_sha256 is null or p_sha256 !~ '^[a-f0-9]{64}$' then raise exception 'Invalid part intent' using errcode='22023';end if;
 off:=(p_number-1)::bigint*s.part_bytes;
 if p_offset is distinct from off or p_bytes is distinct from least(s.part_bytes,s.expected_bytes-off) then raise exception 'Invalid part geometry' using errcode='22023';end if;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
 if found then
  if p.byte_offset<>p_offset or p.byte_length<>p_bytes or p.sha1<>p_sha1 or p.sha256<>p_sha256 then raise exception 'Part intent changed' using errcode='40001';end if;
  return jsonb_build_object('action',case when p.confirmed_at is null then 'reconcile' else 'confirmed' end,'partAttemptId',p.part_attempt_id,'progress',tw_identity.multipart_progress(s));
 end if;
 if p_number<>s.confirmed_parts+1 then raise exception 'Part order conflict' using errcode='40001';end if;
 insert into tw_identity.multipart_upload_parts(session_id,part_number,byte_offset,byte_length,sha1,sha256) values(s.id,p_number,p_offset,p_bytes,p_sha1,p_sha256) returning * into p;
 return jsonb_build_object('action','write','partAttemptId',p.part_attempt_id,'progress',tw_identity.multipart_progress(s));
end $$;

create function tw_identity.multipart_confirm_part(p_session uuid,p_attempt uuid,p_provider_id text,p_number integer,p_bytes bigint,p_sha1 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
 if not found or s.provider_file_id is null or s.provider_file_id is distinct from p_provider_id or p.part_attempt_id is distinct from p_attempt or p.byte_length is distinct from p_bytes or p.sha1 is distinct from p_sha1 then raise exception 'Part evidence mismatch' using errcode='42501';end if;
 if p.confirmed_at is not null then return tw_identity.multipart_progress(s);end if;
 if s.state<>'uploading' or p_number<>s.confirmed_parts+1 then raise exception 'Part confirmation conflict' using errcode='40001';end if;
 update tw_identity.multipart_upload_parts set confirmed_at=clock_timestamp() where session_id=s.id and part_number=p_number;
 update tw_identity.multipart_upload_sessions set confirmed_parts=confirmed_parts+1 where id=s.id returning * into s;
 return tw_identity.multipart_progress(s);
end $$;

create function tw_identity.multipart_status(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin return tw_identity.multipart_progress(tw_identity.multipart_context(p_session));end $$;
-- Private finish authorization only. No provider completion or canonical
-- attachment commit is implemented. Repeat calls never authorize another finish.
create function tw_identity.multipart_begin_finalize(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;hashes jsonb;n bigint;total numeric;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.state='finalize_pending' then return jsonb_build_object('action','reconcile','progress',tw_identity.multipart_progress(s));end if;
 if s.state<>'uploading' or s.confirmed_parts<>s.part_count then raise exception 'Parts incomplete' using errcode='40001';end if;
 select count(*),coalesce(sum(byte_length),0),jsonb_agg(sha1 order by part_number) into n,total,hashes from tw_identity.multipart_upload_parts
 where session_id=s.id and confirmed_at is not null;
 if n<>s.part_count or total<>s.expected_bytes then raise exception 'Part ledger incomplete' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set state='finalize_pending' where id=s.id returning * into s;
 return jsonb_build_object('action','finish','partSha1Array',hashes,'progress',tw_identity.multipart_progress(s));
end $$;
revoke all on function tw_identity.require_multipart_ledger(),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_context(uuid),tw_identity.multipart_begin(uuid,uuid,uuid,integer,integer),tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_claim_part(uuid,integer,bigint,bigint,text,text),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text),tw_identity.multipart_status(uuid),tw_identity.multipart_begin_finalize(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No operational grants. Evidence markers remain owner-only.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on table tw_identity.multipart_upload_sessions,tw_identity.multipart_upload_parts from service_role';
  execute 'revoke all on function tw_identity.require_multipart_ledger(),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_context(uuid),tw_identity.multipart_begin(uuid,uuid,uuid,integer,integer),tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_claim_part(uuid,integer,bigint,bigint,text,text),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text),tw_identity.multipart_status(uuid),tw_identity.multipart_begin_finalize(uuid) from service_role';
 end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass) and relrowsecurity)<>2 then raise exception 'D2 multipart ledger RLS invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart ledger pending part index invalid';end if;
 if exists(select 1 from pg_constraint where conrelid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass) and not convalidated) then raise exception 'D2 multipart ledger unvalidated constraint';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_progress' and p.provolatile='s') or (p.proname<>'multipart_progress' and p.provolatile='v')))<>9 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize')) then raise exception 'D2 multipart ledger function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart ledger public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart ledger function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart ledger private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart ledger Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart ledger requires all twenty-one gates disabled';end if;
 if (select count(*) from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name in ('multipart_sessions_enabled','multipart_cleanup_enabled') and data_type='boolean' and is_nullable='NO' and column_default='false')<>2 then raise exception 'D2 multipart ledger defaults invalid';end if;
 -- No fixtures or provider operations. Test guard and invalid evidence only.
 begin
  perform tw_identity.require_multipart_ledger();
  raise exception 'D2 multipart ledger disabled guard accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_begin(null,null,null,1,1);
  raise exception 'D2 multipart ledger disabled begin accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_status(null::uuid);
  raise exception 'D2 multipart ledger disabled status accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_started(null::uuid,null::text);
  raise exception 'D2 multipart ledger invalid evidence accepted';
 exception when invalid_parameter_value then
  if SQLERRM<>'Invalid provider evidence' then raise;end if;
 end;
end $guard$;
commit;
),
 created_at timestamptz not null default clock_timestamp(),expires_at timestamptz not null,
 unique(destination_id,provider_file_id),
 check((applicant_reservation_id is not null and output_reservation_id is null and output_draft_id is null and case_revision=draft_revision) or
       (applicant_reservation_id is null and output_reservation_id is not null and output_draft_id is not null)),
 check(part_count=(expected_bytes+part_bytes-1)/part_bytes),
 check(confirmed_parts<=part_count),
 check((state='start_pending' and provider_file_id is null and confirmed_parts=0) or
       (state='uploading' and provider_file_id is not null) or
       (state='finalize_pending' and provider_file_id is not null and confirmed_parts=part_count))
);
create table tw_identity.multipart_upload_parts(
 session_id uuid not null references tw_identity.multipart_upload_sessions(id),
 part_number integer not null check(part_number between 1 and 10000),
 part_attempt_id uuid not null unique default gen_random_uuid(),
 byte_offset bigint not null check(byte_offset>=0),byte_length bigint not null check(byte_length between 1 and 5000000000),
 sha1 text not null check(sha1 ~ '^[a-f0-9]{40}$'),sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'),
 claimed_at timestamptz not null default clock_timestamp(),confirmed_at timestamptz,
 primary key(session_id,part_number)
);
create unique index multipart_one_pending_part on tw_identity.multipart_upload_parts(session_id) where confirmed_at is null;
alter table tw_identity.multipart_upload_sessions enable row level security;
alter table tw_identity.multipart_upload_parts enable row level security;
revoke all on tw_identity.multipart_upload_sessions,tw_identity.multipart_upload_parts from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

create function tw_identity.require_multipart_ledger() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_sessions_enabled and multipart_cleanup_enabled and attachment_cleanup_enabled for share;
 if not found then raise exception 'Multipart unavailable' using errcode='42501';end if;
end $$;
-- Bounded summary; no provider ID, reservation coordinates, hash or filename.
create function tw_identity.multipart_progress(s tw_identity.multipart_upload_sessions) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('sessionId',s.id,'bytes',s.expected_bytes,'partBytes',s.part_bytes,'partCount',s.part_count,
 'state',s.state,'confirmedParts',s.confirmed_parts,'confirmedBytes',least(s.expected_bytes,s.confirmed_parts::bigint*s.part_bytes),
 'pendingPart',(select p.part_number from tw_identity.multipart_upload_parts p where p.session_id=s.id and p.confirmed_at is null))
$$;

-- Parent/reservation/destination locks precede the ledger lock. Pin identity,
-- revision, physical binding and the existing single-use transfer attempt.
create function tw_identity.multipart_context(p_session uuid) returns tw_identity.multipart_upload_sessions
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;r tw_identity.attachment_reservations%rowtype;
 o tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;t tw_identity.attachment_transfer_attempts%rowtype;
begin
 perform tw_identity.require_multipart_ledger();
 select * into s from tw_identity.multipart_upload_sessions where id=p_session and actor_id=tw_identity.actor();
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 if s.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(s.applicant_reservation_id,s.draft_revision);
  select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if not found or t.attempt_id is distinct from s.transfer_attempt_id or t.draft_revision<>s.draft_revision or t.state<>'claimed'
   or r.submission_id<>s.submission_id or r.destination_id<>s.destination_id or r.object_id<>s.object_id
   or r.expected_bytes<>s.expected_bytes or r.expected_sha256<>s.expected_sha256 or r.expected_mime<>s.expected_mime or r.expires_at<>s.expires_at then raise exception 'Multipart scope changed' using errcode='40001';end if;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and staff_output_transfers_enabled and staff_output_cleanup_worker_enabled) then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
  o:=tw_identity.output_transfer_context(s.output_draft_id,s.output_reservation_id,s.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=s.output_draft_id;
  if d.submission_id<>s.submission_id or d.case_revision<>s.case_revision or o.attempt_id is distinct from s.transfer_attempt_id or o.claim_revision is distinct from s.draft_revision or o.generation is not null
   or o.destination_id<>s.destination_id or o.object_id<>s.object_id or o.expected_bytes<>s.expected_bytes or o.expected_sha256<>s.expected_sha256 or o.expected_mime<>s.expected_mime or o.expires_at<>s.expires_at then raise exception 'Multipart scope changed' using errcode='40001';end if;
 end if;
 if not tw_identity.physical_binding_matches(s.destination_id,s.binding_mode,s.binding_fingerprint) or not exists(
  select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m
  where m->>'destinationId'=s.destination_id::text and m->>'mode'=s.binding_mode and m->>'fingerprint'=s.binding_fingerprint
 ) then raise exception 'Multipart binding changed' using errcode='42501';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.expires_at<=clock_timestamp() then raise exception 'Multipart expired' using errcode='40001';end if;
 return s;
end $$;

-- Internal admission uses the same reservation and single-use claim as the
-- existing transfer. Reservation capacity is charged exactly once.
-- The first response alone authorizes a future provider start; replay returns
-- resume, including when start outcome is unknown. No new upload is started.
create function tw_identity.multipart_begin(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;o tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;
 s tw_identity.multipart_upload_sessions%rowtype;v jsonb;m jsonb;bytes bigint;part_size bigint;expiry timestamptz;dst uuid;
begin
 perform tw_identity.require_multipart_ledger();
 if p_submission is null or p_res is null or p_case_revision is null or p_revision is null or p_case_revision<1 or p_revision<1 then raise exception 'Invalid multipart request' using errcode='22023';end if;
 if p_draft is null then
  r:=tw_identity.attachment_transfer_context(p_res,p_revision);
  if r.submission_id<>p_submission or p_case_revision<>p_revision then raise exception 'Access denied' using errcode='42501';end if;
  bytes:=r.expected_bytes;expiry:=r.expires_at;dst:=r.destination_id;
  select * into s from tw_identity.multipart_upload_sessions where applicant_reservation_id=p_res;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and staff_output_transfers_enabled and staff_output_cleanup_worker_enabled) then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
  o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=p_draft;
  if d.submission_id<>p_submission or d.case_revision<>p_case_revision then raise exception 'Access denied' using errcode='42501';end if;
  bytes:=o.expected_bytes;expiry:=o.expires_at;dst:=o.destination_id;
  select * into s from tw_identity.multipart_upload_sessions where output_reservation_id=p_res;
 end if;
 if s.id is not null then
  s:=tw_identity.multipart_context(s.id);
  return jsonb_build_object('action','resume','progress',tw_identity.multipart_progress(s));
 end if;
 -- Use the same deterministic geometry as the TypeScript planner.
 if bytes not between 5000001 and 10000000000000 then raise exception 'Invalid multipart size' using errcode='22023';end if;
 part_size:=least(bytes-1,greatest(8388608::bigint,(bytes+9999)/10000));
 select x into strict m from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) x where x->>'destinationId'=dst::text;
 if not tw_identity.physical_binding_matches(dst,m->>'mode',m->>'fingerprint') then raise exception 'Invalid binding' using errcode='42501';end if;
 if p_draft is null then v:=tw_identity.claim_attachment_transfer(p_res,p_revision);
 else v:=tw_identity.claim_output_attachment(p_draft,p_res,p_revision);end if;
 insert into tw_identity.multipart_upload_sessions(applicant_reservation_id,output_reservation_id,output_draft_id,submission_id,actor_id,destination_id,binding_mode,binding_fingerprint,object_id,transfer_attempt_id,case_revision,draft_revision,expected_bytes,expected_sha256,expected_mime,part_bytes,part_count,expires_at)
 values(case when p_draft is null then p_res end,case when p_draft is not null then p_res end,p_draft,p_submission,tw_identity.actor(),dst,m->>'mode',m->>'fingerprint',(v->>'objectId')::uuid,(v->>'attemptId')::uuid,p_case_revision,p_revision,bytes,v->>'expectedSha256',v->>'expectedMime',part_size,((bytes+part_size-1)/part_size)::integer,expiry)
 returning * into s;
 return jsonb_build_object('action','start','progress',tw_identity.multipart_progress(s));
end $$;

-- Evidence markers are owner-only internal functions. A future narrow service
-- wrapper must authenticate the restricted runtime and validate exact provider
-- evidence, including after actor revocation. Never expose these to browsers.
create function tw_identity.multipart_record_started(p_session uuid,p_provider_id text) returns void
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 if p_provider_id is null or p_provider_id !~ '^[A-Za-z0-9._-]{1,512}$' then raise exception 'Invalid provider evidence' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.provider_file_id is not null then
  if s.provider_file_id<>p_provider_id then raise exception 'Provider identity changed' using errcode='40001';end if;
  return;
 end if;
 if s.state<>'start_pending' then raise exception 'Invalid multipart state' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set provider_file_id=p_provider_id,state='uploading' where id=p_session;
end $$;

create function tw_identity.multipart_claim_part(p_session uuid,p_number integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;off bigint;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.state<>'uploading' then raise exception 'Multipart not writable' using errcode='40001';end if;
 if p_number is null or p_number not between 1 and s.part_count or p_sha1 is null or p_sha1 !~ '^[a-f0-9]{40}$' or p_sha256 is null or p_sha256 !~ '^[a-f0-9]{64}$' then raise exception 'Invalid part intent' using errcode='22023';end if;
 off:=(p_number-1)::bigint*s.part_bytes;
 if p_offset is distinct from off or p_bytes is distinct from least(s.part_bytes,s.expected_bytes-off) then raise exception 'Invalid part geometry' using errcode='22023';end if;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
 if found then
  if p.byte_offset<>p_offset or p.byte_length<>p_bytes or p.sha1<>p_sha1 or p.sha256<>p_sha256 then raise exception 'Part intent changed' using errcode='40001';end if;
  return jsonb_build_object('action',case when p.confirmed_at is null then 'reconcile' else 'confirmed' end,'partAttemptId',p.part_attempt_id,'progress',tw_identity.multipart_progress(s));
 end if;
 if p_number<>s.confirmed_parts+1 then raise exception 'Part order conflict' using errcode='40001';end if;
 insert into tw_identity.multipart_upload_parts(session_id,part_number,byte_offset,byte_length,sha1,sha256) values(s.id,p_number,p_offset,p_bytes,p_sha1,p_sha256) returning * into p;
 return jsonb_build_object('action','write','partAttemptId',p.part_attempt_id,'progress',tw_identity.multipart_progress(s));
end $$;

create function tw_identity.multipart_confirm_part(p_session uuid,p_attempt uuid,p_provider_id text,p_number integer,p_bytes bigint,p_sha1 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
 if not found or s.provider_file_id is null or s.provider_file_id is distinct from p_provider_id or p.part_attempt_id is distinct from p_attempt or p.byte_length is distinct from p_bytes or p.sha1 is distinct from p_sha1 then raise exception 'Part evidence mismatch' using errcode='42501';end if;
 if p.confirmed_at is not null then return tw_identity.multipart_progress(s);end if;
 if s.state<>'uploading' or p_number<>s.confirmed_parts+1 then raise exception 'Part confirmation conflict' using errcode='40001';end if;
 update tw_identity.multipart_upload_parts set confirmed_at=clock_timestamp() where session_id=s.id and part_number=p_number;
 update tw_identity.multipart_upload_sessions set confirmed_parts=confirmed_parts+1 where id=s.id returning * into s;
 return tw_identity.multipart_progress(s);
end $$;

create function tw_identity.multipart_status(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin return tw_identity.multipart_progress(tw_identity.multipart_context(p_session));end $$;
-- Private finish authorization only. No provider completion or canonical
-- attachment commit is implemented. Repeat calls never authorize another finish.
create function tw_identity.multipart_begin_finalize(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;hashes jsonb;n bigint;total numeric;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.state='finalize_pending' then return jsonb_build_object('action','reconcile','progress',tw_identity.multipart_progress(s));end if;
 if s.state<>'uploading' or s.confirmed_parts<>s.part_count then raise exception 'Parts incomplete' using errcode='40001';end if;
 select count(*),coalesce(sum(byte_length),0),jsonb_agg(sha1 order by part_number) into n,total,hashes from tw_identity.multipart_upload_parts
 where session_id=s.id and confirmed_at is not null;
 if n<>s.part_count or total<>s.expected_bytes then raise exception 'Part ledger incomplete' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set state='finalize_pending' where id=s.id returning * into s;
 return jsonb_build_object('action','finish','partSha1Array',hashes,'progress',tw_identity.multipart_progress(s));
end $$;
revoke all on function tw_identity.require_multipart_ledger(),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_context(uuid),tw_identity.multipart_begin(uuid,uuid,uuid,integer,integer),tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_claim_part(uuid,integer,bigint,bigint,text,text),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text),tw_identity.multipart_status(uuid),tw_identity.multipart_begin_finalize(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No operational grants. Evidence markers remain owner-only.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on table tw_identity.multipart_upload_sessions,tw_identity.multipart_upload_parts from service_role';
  execute 'revoke all on function tw_identity.require_multipart_ledger(),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_context(uuid),tw_identity.multipart_begin(uuid,uuid,uuid,integer,integer),tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_claim_part(uuid,integer,bigint,bigint,text,text),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text),tw_identity.multipart_status(uuid),tw_identity.multipart_begin_finalize(uuid) from service_role';
 end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass) and relrowsecurity)<>2 then raise exception 'D2 multipart ledger RLS invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart ledger pending part index invalid';end if;
 if exists(select 1 from pg_constraint where conrelid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass) and not convalidated) then raise exception 'D2 multipart ledger unvalidated constraint';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_progress' and p.provolatile='s') or (p.proname<>'multipart_progress' and p.provolatile='v')))<>9 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize')) then raise exception 'D2 multipart ledger function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_multipart_ledger','multipart_progress','multipart_context','multipart_begin','multipart_record_started','multipart_claim_part','multipart_confirm_part','multipart_status','multipart_begin_finalize') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart ledger public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart ledger function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart ledger private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart ledger Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart ledger prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart ledger requires all twenty-one gates disabled';end if;
 if (select count(*) from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name in ('multipart_sessions_enabled','multipart_cleanup_enabled') and data_type='boolean' and is_nullable='NO' and column_default='false')<>2 then raise exception 'D2 multipart ledger defaults invalid';end if;
 -- No fixtures or provider operations. Test guard and invalid evidence only.
 begin
  perform tw_identity.require_multipart_ledger();
  raise exception 'D2 multipart ledger disabled guard accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_begin(null,null,null,1,1);
  raise exception 'D2 multipart ledger disabled begin accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_status(null::uuid);
  raise exception 'D2 multipart ledger disabled status accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_started(null::uuid,null::text);
  raise exception 'D2 multipart ledger invalid evidence accepted';
 exception when invalid_parameter_value then
  if SQLERRM<>'Invalid provider evidence' then raise;end if;
 end;
end $guard$;
commit;
