-- 13D9C: inert extension to 13D9B; NOT a production migration.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9C draft: requires canonical writer cutover, reviewed limits and publication integration';
end $interlock$;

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
rollback;
