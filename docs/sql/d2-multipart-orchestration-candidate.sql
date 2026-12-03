-- Private orchestration boundary. No grants until multipart cleanup and live
-- provider / restricted TLS verification are complete.
begin;
alter table tw_identity.multipart_upload_sessions add column finished_generation text,
 add constraint multipart_finished_generation check(finished_generation is null or
 (state='finalize_pending' and finished_generation=provider_file_id and finished_generation ~ '^[A-Za-z0-9._-]{1,512}$'));

-- Do not let single-object marker, commit or cleanup functions accidentally
-- consume a multipart claim. A later dedicated atomic commit/cleanup migration
-- must replace these guards with its own narrowly authorized transition.
create function tw_identity.guard_multipart_legacy() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='attachment_transfer_attempts' then
  if exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.reservation_id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
  end if;
 elsif tg_table_name='attachment_reservations' then
  if new.released_at is distinct from old.released_at and exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.id) then
   raise exception 'Multipart cleanup requires dedicated transition' using errcode='42501';
  end if;
 elsif tg_table_name='approval_output_reservations' then
  if (new.generation is distinct from old.generation or new.committed_at is distinct from old.committed_at or new.attachment_id is distinct from old.attachment_id or new.released_at is distinct from old.released_at or new.attempt_id is distinct from old.attempt_id)
   and exists(select 1 from tw_identity.multipart_upload_sessions where output_reservation_id=old.id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
  end if;
 end if;
 return new;
end $$;
create trigger multipart_legacy_attempt_guard before update on tw_identity.attachment_transfer_attempts for each row execute function tw_identity.guard_multipart_legacy();
create trigger multipart_legacy_applicant_guard before update on tw_identity.attachment_reservations for each row execute function tw_identity.guard_multipart_legacy();
create trigger multipart_legacy_output_guard before update on tw_identity.approval_output_reservations for each row execute function tw_identity.guard_multipart_legacy();

-- Internal-only envelope. Never return this projection from HTTP.
create function tw_identity.multipart_work_projection(s tw_identity.multipart_upload_sessions,p_action text,p_part_attempt uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare intents jsonb:='[]'::jsonb;
begin
 if p_action='finish' then
  select coalesce(jsonb_agg(jsonb_build_object('partNumber',p.part_number,'offset',p.byte_offset,'bytes',p.byte_length,'sha1',p.sha1,'sha256',p.sha256) order by p.part_number),'[]'::jsonb)
  into intents from tw_identity.multipart_upload_parts p where p.session_id=s.id and p.confirmed_at is not null;
 end if;
 return jsonb_build_object('action',p_action,'progress',tw_identity.multipart_progress(s),
 'target',jsonb_build_object('sessionId',s.id,'objectId',s.object_id,'destinationId',s.destination_id,'bytes',s.expected_bytes,'partBytes',s.part_bytes,'partCount',s.part_count,'sha256',s.expected_sha256,'expiresAt',floor(extract(epoch from s.expires_at)*1000)::bigint),
 'transferAttemptId',s.transfer_attempt_id,'fingerprint',s.binding_fingerprint,'mode',s.binding_mode,
 'providerId',s.provider_file_id,'partAttemptId',p_part_attempt,'intents',intents,'finished',s.finished_generation is not null);
end $$;
create function tw_identity.multipart_begin_work(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v jsonb;s tw_identity.multipart_upload_sessions%rowtype;
begin
 v:=tw_identity.multipart_begin(p_submission,p_draft,p_res,p_case_revision,p_revision);
 s:=tw_identity.multipart_context((v->'progress'->>'sessionId')::uuid);
 return tw_identity.multipart_work_projection(s,case when v->>'action'='start' then 'start' when s.state='start_pending' then 'reconcile_start' else 'status' end);
end $$;

-- Explicit resource scope checked before invoking any command.
create function tw_identity.multipart_scoped_work(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;v jsonb;action text;part_attempt uuid;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.submission_id is distinct from p_submission or s.output_draft_id is distinct from p_draft or coalesce(s.applicant_reservation_id,s.output_reservation_id) is distinct from p_res
 or s.case_revision is distinct from p_case_revision or s.draft_revision is distinct from p_revision then raise exception 'Multipart scope mismatch' using errcode='42501';end if;
 if p_kind='part' then
  if s.finished_generation is not null then raise exception 'Multipart finished' using errcode='40001';end if;
  v:=tw_identity.multipart_claim_part(s.id,p_part,p_offset,p_bytes,p_sha1,p_sha256);
  action:=v->>'action';part_attempt:=(v->>'partAttemptId')::uuid;
 elsif p_kind='finish' then
  if s.finished_generation is not null then action:='finished';
  else v:=tw_identity.multipart_begin_finalize(s.id);action:=case when v->>'action'='finish' then 'finish' else 'reconcile_finish' end;end if;
 elsif p_kind='status' then action:='status';
 else raise exception 'Invalid multipart command' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_work_projection(s,action,part_attempt);
end $$;

-- Actor-independent fact recording, not a grant or write authorization. Pin
-- exact immutable session coordinates; retain facts after expiry/gate changes.
-- No update to canonical reservation evidence or release of capacity.
create function tw_identity.multipart_record_evidence(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode
 or p_provider is null or p_provider !~ '^[A-Za-z0-9._-]{1,512}$' then raise exception 'Multipart evidence mismatch' using errcode='42501';end if;
 if p_kind='start' then
  perform tw_identity.multipart_record_started(s.id,p_provider);
 elsif p_kind='part' then
  select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
  if not found or p.sha256 is distinct from p_sha256 then raise exception 'Multipart part evidence mismatch' using errcode='42501';end if;
  perform tw_identity.multipart_confirm_part(s.id,p_part_attempt,p_provider,p_number,p_bytes,p_sha1);
 elsif p_kind='finish' then
  if s.state<>'finalize_pending' or s.provider_file_id is distinct from p_provider or s.expected_bytes is distinct from p_bytes or s.expected_sha256 is distinct from p_sha256
   then raise exception 'Multipart finish evidence mismatch' using errcode='42501';end if;
  update tw_identity.multipart_upload_sessions set finished_generation=p_provider where id=s.id and finished_generation is null;
 else raise exception 'Invalid evidence kind' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_progress(s);
end $$;
revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
