-- 13D10H: disabled canonical claim, spend, observation primitives and capacity.
-- No external machine execution, budget seeds, provider I/O, publication,
-- recovery or cleanup. Slot ID required by 13D10G registry and ledger.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate,tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2,tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2 IN ACCESS EXCLUSIVE MODE;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid JOIN pg_catalog.pg_roles mm ON mm.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE rr.rolname='tw_attachment_http_owner' AND mm.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=1 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid WHERE rr.rolname='tw_attachment_http_owner')=1) OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL pg_catalog.jsonb_each(pg_catalog.to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles rr WHERE rr.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_catalog.pg_has_role('authenticator',rr.oid,'MEMBER'))
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login') AND rolcanlogin)
 OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2)
 THEN RAISE EXCEPTION 'Storage boundary must remain disabled and empty';END IF;
 IF EXISTS(SELECT 1 FROM (VALUES ('tw_identity.storage_lock_budget_v2()'),('tw_identity.storage_check_budget_v2(uuid,bigint,integer)'),('tw_identity.storage_claim_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text)'),('tw_identity.storage_authorized_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text)'),('tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text)'),('tw_identity.storage_observe_v2(uuid,uuid,text,text,text)'),('tw_identity.storage_mark_unknown_v2(uuid,uuid,text)'),('tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text)'),('tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text)'),('public.tw_attachment_http_v2_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text)'),('public.tw_attachment_http_v2_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text)')) v(sig) WHERE to_regprocedure(v.sig) IS NOT NULL)
 OR EXISTS(SELECT 1 FROM (VALUES ('tw_identity.attachment_transfer_context(uuid,integer)'),('tw_identity.output_transfer_context(uuid,uuid,integer)'),('tw_identity.claim_attachment_transfer(uuid,integer)'),('tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'),('tw_identity.require_output_draft_scope(uuid,uuid)'),('tw_identity.require_staff_output_transfer()'),('tw_identity.destination_charged_bytes(uuid)'),('tw_identity.require_multipart_ledger()')) v(sig) LEFT JOIN pg_proc p ON p.oid=to_regprocedure(v.sig) WHERE p.oid IS NULL OR NOT p.prosecdef OR p.proowner<>(SELECT oid FROM pg_roles WHERE rolname='postgres'))
 THEN RAISE EXCEPTION 'Canonical operation dependency mismatch or collision';END IF;
END $preflight$;
create function tw_identity.storage_lock_budget_v2() returns void
language plpgsql security invoker set search_path='' as $f$
begin
 perform 1 from tw_identity.storage_attempt_budget_v2 where singleton for update;
 if not found then raise exception 'Storage admission unavailable' using errcode='42501';end if;
end $f$;
create function tw_identity.storage_check_budget_v2(p_destination uuid,p_new_bytes bigint,p_new_count integer)
 returns void language plpgsql security invoker set search_path='' as $f$
declare g tw_identity.storage_attempt_budget_v2%rowtype;
 d tw_identity.storage_destination_budget_v2%rowtype;
 q bigint; n bigint; total numeric; dn bigint; dt numeric; charged numeric;
begin
 perform tw_identity.storage_lock_budget_v2();
 if p_new_bytes is null or p_new_count is null or
  not ((p_new_count=0 and p_new_bytes=0) or (p_new_count=1 and p_new_bytes between 1 and 10485760)) then
  raise exception 'Invalid storage admission' using errcode='22023';
 end if;
 select * into strict g from tw_identity.storage_attempt_budget_v2 where singleton for update;
 select quota_bytes into strict q from tw_identity.attachment_destinations
 where id=p_destination and enabled and verified_at is not null;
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
create function tw_identity.storage_spend_v2(
 p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,
 p_part integer,p_length bigint,p_sha1 text,p_sha256 text
) returns boolean language plpgsql security invoker set search_path='' as $fn$
declare a tw_identity.storage_attempts_v2%rowtype;
 d tw_identity.storage_dispatch_v2%rowtype;
 n integer;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt for update;
 select * into d from tw_identity.storage_dispatch_v2 where operation_id=p_operation;
 if found then
  if (d.attempt_id,d.sequence,d.action,d.intent_digest,d.part_number,d.part_length,d.part_sha1,d.part_sha256)
     is distinct from (p_attempt,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256) then
   raise exception 'Operation conflict' using errcode='40001';
  end if;
  return false;
 end if;
 if a.recovery_frozen_at is not null or a.published_at is not null or a.cleaned_at is not null or a.phase not in ('reserved','executing') or a.expires_at<=clock_timestamp() or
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
 perform tw_identity.storage_lock_budget_v2();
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
 if a.recovery_frozen_at is not null or a.published_at is not null or a.cleaned_at is not null or a.phase<>'executing' or d.state<>'spent' or p_provider is null or p_provider !~ '^[A-Za-z0-9._-]{1,512}$' then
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
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt for update;
 if a.phase<>'executing' then raise exception 'Attempt unavailable' using errcode='40001';end if;
 update tw_identity.storage_dispatch_v2 set state='unknown',observed_at=clock_timestamp()
 where attempt_id=p_attempt and operation_id=p_operation and intent_digest=p_intent and state='spent';
 if not found then raise exception 'Unknown operation' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set phase='uncertain' where attempt_id=p_attempt;
end $fn$;
create function tw_identity.storage_claim_v2(
 p_actor uuid,p_session uuid,p_submission uuid,p_draft uuid,p_res uuid,
 p_case_revision integer,p_revision integer,p_kind text
) returns jsonb language plpgsql security invoker set search_path='' as $f$
declare r tw_identity.attachment_reservations%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
 d tw_identity.approval_output_drafts%rowtype;
 t tw_identity.attachment_transfer_attempts%rowtype;
 claim jsonb; manifest jsonb; binding jsonb; dst uuid; obj uuid; aid uuid; slot uuid;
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
  dst:=r.destination_id;obj:=r.object_id;slot:=r.slot_id;n:=r.expected_bytes;h:=r.expected_sha256;mime:=r.expected_mime;expiry:=r.expires_at;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(p_submission,p_draft);
  o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
  select x.submission_id,x.case_revision,x.author_id into strict d.submission_id,d.case_revision,d.author_id from tw_identity.approval_output_drafts x where x.id=p_draft;
  if d.submission_id is distinct from p_submission or d.author_id is distinct from p_actor or (p_case_revision is not null and d.case_revision is distinct from p_case_revision)
   or o.released_at is not null then raise exception 'Access denied' using errcode='42501';end if;
  p_case_revision:=d.case_revision;
  dst:=o.destination_id;obj:=o.object_id;slot:=o.slot_id;n:=o.expected_bytes;h:=o.expected_sha256;mime:=o.expected_mime;expiry:=o.expires_at;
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
  select x.attempt_id,x.state,x.generation,x.draft_revision into strict t.attempt_id,t.state,t.generation,t.draft_revision from tw_identity.attachment_transfer_attempts x where x.reservation_id=p_res for update;
  aid:=t.attempt_id;
  if t.state<>'claimed' or t.generation is not null or t.draft_revision<>p_revision then
   raise exception 'Claim unavailable' using errcode='40001';end if;
 else
  claim:=tw_identity.service_claim_output_attachment(p_submission,p_draft,p_res,p_revision);
  select x.attempt_id,x.generation,x.committed_at,x.claim_revision,x.slot_id into strict o.attempt_id,o.generation,o.committed_at,o.claim_revision,o.slot_id from tw_identity.approval_output_reservations x where x.id=p_res;
  if o.slot_id is distinct from slot then raise exception 'Slot conflict' using errcode='40001';end if;
  aid:=o.attempt_id;
  if aid is null or o.generation is not null or o.committed_at is not null
   or o.claim_revision is distinct from p_revision then raise exception 'Claim unavailable' using errcode='40001';end if;
 end if;
 if aid is null or claim->>'attemptId' is distinct from aid::text or claim->>'objectId' is distinct from obj::text
 or claim->>'reservationId' is distinct from p_res::text or claim->>'destinationId' is distinct from dst::text
 or claim->>'expectedBytes' is distinct from n::text or claim->>'expectedSha256' is distinct from h
 or claim->>'expectedMime' is distinct from mime then raise exception 'Claim conflict' using errcode='40001';end if;
 insert into tw_identity.storage_attempts_v2(attempt_id,applicant_reservation_id,output_reservation_id,output_draft_id,
 submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,case_revision,
 expected_bytes,expected_sha256,expected_mime,transfer_kind,part_bytes,part_count,expires_at)
 values(aid,case when p_draft is null then p_res end,case when p_draft is not null then p_res end,p_draft,
 p_submission,p_actor,p_session,dst,binding->>'fingerprint',binding->>'mode',obj,slot,p_revision,
 case when p_draft is not null then p_case_revision end,n,h,mime,p_kind,part_size,parts,expiry);
 -- Private machine response only; never serialize to browser.
 return claim||jsonb_build_object('mode',binding->>'mode','fingerprint',binding->>'fingerprint',
 'transferKind',p_kind,'partBytes',part_size,'partCount',parts,'caseRevision',p_case_revision,'slotId',slot);
end $f$;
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
 if a.recovery_frozen_at is not null or a.published_at is not null or a.cleaned_at is not null or a.expires_at<=clock_timestamp()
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
  select x.attempt_id,x.state,x.generation,x.draft_revision into strict t.attempt_id,t.state,t.generation,t.draft_revision from tw_identity.attachment_transfer_attempts x where x.reservation_id=r.id for update;
  if r.released_at is not null or r.applicant_id is distinct from a.actor_id or r.submission_id is distinct from a.submission_id
   or (r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state<>'claimed' or t.generation is not null then raise exception 'Claim conflict' using errcode='40001';end if;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select x.submission_id,x.case_revision,x.author_id into strict d.submission_id,d.case_revision,d.author_id from tw_identity.approval_output_drafts x where x.id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.author_id is distinct from a.actor_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is not null or o.committed_at is not null
   or (o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Claim conflict' using errcode='40001';end if;
 end if;
 if a.transfer_kind='multipart' then
  perform tw_identity.require_multipart_ledger();
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled) then raise exception 'Multipart commit unavailable' using errcode='42501';end if;
 end if;
 perform tw_identity.storage_check_budget_v2(a.destination_id,0,0);
 return tw_identity.storage_spend_v2(p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);
end $f$;
create function tw_attachment_http_private.claim_v2(
 p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,
 p_case_revision integer,p_revision integer,p_kind text
) returns jsonb language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_claim_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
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
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 perform tw_identity.storage_lock_budget_v2();
 if p_action is distinct from 'put' or not exists(select 1 from tw_identity.storage_attempts_v2 where attempt_id=p_attempt and transfer_kind='single') then raise exception 'Single scope denied' using errcode='42501';end if;
 v:=tw_identity.storage_authorized_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
CREATE FUNCTION public.tw_attachment_http_v2_claim(
 p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,
 p_case_revision integer,p_revision integer,p_kind text
) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $rpc$ SELECT tw_attachment_http_private.claim_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind) $rpc$;
CREATE FUNCTION public.tw_attachment_http_v2_spend(
 p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,
 p_part integer,p_length bigint,p_sha1 text,p_sha256 text
) RETURNS boolean LANGUAGE sql SECURITY INVOKER SET search_path='' AS $rpc$ SELECT tw_attachment_http_private.spend_v2(p_actor,p_session,p_manifest,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256) $rpc$;
REVOKE ALL ON FUNCTION tw_identity.storage_lock_budget_v2(),
 tw_identity.storage_check_budget_v2(uuid,bigint,integer),
 tw_identity.storage_claim_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text),
 tw_identity.storage_authorized_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_observe_v2(uuid,uuid,text,text,text),
 tw_identity.storage_mark_unknown_v2(uuid,uuid,text),
 tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text),
 public.tw_attachment_http_v2_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 public.tw_attachment_http_v2_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_api_login,tw_attachment_cleanup,tw_attachment_cleanup_login,tw_storage_v2_registry_owner;
GRANT EXECUTE ON FUNCTION tw_identity.storage_lock_budget_v2(),
 tw_identity.storage_check_budget_v2(uuid,bigint,integer),
 tw_identity.storage_claim_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text),
 tw_identity.storage_authorized_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text),
 tw_identity.storage_observe_v2(uuid,uuid,text,text,text),
 tw_identity.storage_mark_unknown_v2(uuid,uuid,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.attachment_transfer_context(uuid,integer),
 tw_identity.output_transfer_context(uuid,uuid,integer),
 tw_identity.claim_attachment_transfer(uuid,integer),
 tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer),
 tw_identity.require_output_draft_scope(uuid,uuid),
 tw_identity.require_staff_output_transfer(),
 tw_identity.destination_charged_bytes(uuid),
 tw_identity.require_multipart_ledger() TO tw_attachment_http_owner;
-- Global budget aggregates require all v2 rows, but only private fixed
-- functions execute as this non-login owner. No raw machine-role access.
GRANT SELECT,INSERT ON tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2 TO tw_attachment_http_owner;
GRANT UPDATE(phase,generation,provider_session) ON tw_identity.storage_attempts_v2 TO tw_attachment_http_owner;
GRANT UPDATE(state,observed_at,result_digest) ON tw_identity.storage_dispatch_v2 TO tw_attachment_http_owner;
CREATE POLICY storage_v2_transfer_attempt_select ON tw_identity.storage_attempts_v2 FOR SELECT TO tw_attachment_http_owner USING(true);
CREATE POLICY storage_v2_transfer_attempt_insert ON tw_identity.storage_attempts_v2 FOR INSERT TO tw_attachment_http_owner WITH CHECK(phase='reserved' AND published_at IS NULL AND recovery_frozen_at IS NULL AND cleaned_at IS NULL);
CREATE POLICY storage_v2_transfer_attempt_update ON tw_identity.storage_attempts_v2 FOR UPDATE TO tw_attachment_http_owner USING(recovery_frozen_at IS NULL AND cleaned_at IS NULL AND published_at IS NULL) WITH CHECK(recovery_frozen_at IS NULL AND cleaned_at IS NULL AND published_at IS NULL);
CREATE POLICY storage_v2_transfer_dispatch_select ON tw_identity.storage_dispatch_v2 FOR SELECT TO tw_attachment_http_owner USING(true);
CREATE POLICY storage_v2_transfer_dispatch_insert ON tw_identity.storage_dispatch_v2 FOR INSERT TO tw_attachment_http_owner WITH CHECK(state='spent');
CREATE POLICY storage_v2_transfer_dispatch_update ON tw_identity.storage_dispatch_v2 FOR UPDATE TO tw_attachment_http_owner USING(state='spent') WITH CHECK(state IN ('acknowledged','unknown'));
GRANT SELECT ON tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2 TO tw_attachment_http_owner;
GRANT UPDATE(singleton) ON tw_identity.storage_attempt_budget_v2 TO tw_attachment_http_owner;
GRANT UPDATE(destination_id) ON tw_identity.storage_destination_budget_v2 TO tw_attachment_http_owner;
CREATE POLICY storage_v2_budget_select ON tw_identity.storage_attempt_budget_v2 FOR SELECT TO tw_attachment_http_owner USING(true);
CREATE POLICY storage_v2_budget_lock ON tw_identity.storage_attempt_budget_v2 FOR UPDATE TO tw_attachment_http_owner USING(true) WITH CHECK(false);
CREATE POLICY storage_v2_destination_select ON tw_identity.storage_destination_budget_v2 FOR SELECT TO tw_attachment_http_owner USING(true);
CREATE POLICY storage_v2_destination_lock ON tw_identity.storage_destination_budget_v2 FOR UPDATE TO tw_attachment_http_owner USING(true) WITH CHECK(false);
-- Existing context definers return and lock exact canonical reservations
-- and destination. Only minimal projection reads and attempt row locks
-- are additionally needed; no managed Auth access or raw business writes.
GRANT SELECT(case_revision,author_id) ON tw_identity.approval_output_drafts TO tw_attachment_http_owner;
GRANT SELECT(generation,committed_at,claim_revision,slot_id) ON tw_identity.approval_output_reservations TO tw_attachment_http_owner;
GRANT SELECT(reservation_id,attempt_id,draft_revision,state,generation) ON tw_identity.attachment_transfer_attempts TO tw_attachment_http_owner;
GRANT UPDATE(reservation_id) ON tw_identity.attachment_transfer_attempts TO tw_attachment_http_owner;
CREATE POLICY storage_v2_transfer_legacy_attempt_read ON tw_identity.attachment_transfer_attempts FOR SELECT TO tw_attachment_http_owner USING(EXISTS(SELECT 1 FROM tw_identity.attachment_reservations r WHERE r.id=attachment_transfer_attempts.reservation_id));
CREATE POLICY storage_v2_transfer_legacy_attempt_lock ON tw_identity.attachment_transfer_attempts FOR UPDATE TO tw_attachment_http_owner USING(EXISTS(SELECT 1 FROM tw_identity.attachment_reservations r WHERE r.id=attachment_transfer_attempts.reservation_id)) WITH CHECK(false);
GRANT SELECT(object_id,applicant_reservation_id,output_reservation_id,destination_id) ON tw_identity.multipart_upload_sessions TO tw_attachment_http_owner;
CREATE POLICY storage_v2_legacy_multipart_read ON tw_identity.multipart_upload_sessions FOR SELECT TO tw_attachment_http_owner USING(EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m WHERE m->>'destinationId'=multipart_upload_sessions.destination_id::text));
GRANT SELECT(id,quota_bytes,enabled,verified_at) ON tw_identity.attachment_destinations TO tw_attachment_http_owner;
CREATE POLICY storage_v2_transfer_destination_read ON tw_identity.attachment_destinations FOR SELECT TO tw_attachment_http_owner USING(EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m WHERE m->>'destinationId'=attachment_destinations.id::text));
GRANT SELECT(multipart_commit_enabled) ON tw_identity.data_intake_gate TO tw_attachment_http_owner;
GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text) OWNER TO tw_attachment_http_owner;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_owner;
REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;
DO $invariants$
DECLARE f record; o oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner'); installer oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres');
BEGIN
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid JOIN pg_catalog.pg_roles mm ON mm.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE rr.rolname='tw_attachment_http_owner' AND mm.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=1 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid WHERE rr.rolname='tw_attachment_http_owner')=1) OR has_schema_privilege(o,'tw_attachment_http_private','CREATE') THEN RAISE EXCEPTION 'Unexpected owner membership';END IF;
 FOR f IN SELECT p.oid,p.proowner,p.prosecdef,p.proconfig,v.kind FROM (VALUES ('tw_identity.storage_lock_budget_v2()','internal'),
 ('tw_identity.storage_check_budget_v2(uuid,bigint,integer)','internal'),
 ('tw_identity.storage_claim_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text)','internal'),
 ('tw_identity.storage_authorized_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text)','internal'),
 ('tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text)','internal'),
 ('tw_identity.storage_observe_v2(uuid,uuid,text,text,text)','internal'),
 ('tw_identity.storage_mark_unknown_v2(uuid,uuid,text)','internal'),
 ('tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text)','private'),
 ('tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text)','private'),
 ('public.tw_attachment_http_v2_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text)','public'),
 ('public.tw_attachment_http_v2_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text)','public')) v(sig,kind) LEFT JOIN pg_proc p ON p.oid=to_regprocedure(v.sig)
 LOOP
 IF f.oid IS NULL OR f.proowner IS DISTINCT FROM (CASE WHEN f.kind='private' THEN o ELSE installer END)
 OR f.prosecdef IS DISTINCT FROM (f.kind='private') OR coalesce('search_path=""'=ANY(f.proconfig),false) IS NOT TRUE
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f.oid AND a.grantee<>p.proowner AND NOT(f.kind='internal' AND a.grantee=o AND a.privilege_type='EXECUTE' AND NOT a.is_grantable))
 OR EXISTS(SELECT 1 FROM pg_roles rr WHERE rr.rolname IN ('anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner') AND has_function_privilege(rr.oid,f.oid,'EXECUTE'))
 THEN RAISE EXCEPTION 'Unexpected v2 function permission';END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace CROSS JOIN pg_roles rr WHERE n.nspname='tw_identity' AND c.relname IN ('storage_attempts_v2','storage_dispatch_v2','storage_attempt_budget_v2','storage_destination_budget_v2','storage_object_identity_v2') AND rr.rolname IN ('anon','authenticated','service_role','authenticator','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner') AND (has_table_privilege(rr.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(rr.oid,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')))
 THEN RAISE EXCEPTION 'Unexpected external ledger permission';END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2) THEN RAISE EXCEPTION 'V2 must remain empty';END IF;
END $invariants$;
