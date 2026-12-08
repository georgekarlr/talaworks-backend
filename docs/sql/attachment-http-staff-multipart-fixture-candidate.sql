-- Disposable staff multipart RPCs, separate from applicant and cleanup paths.
begin;
do $$begin if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;end $$;
-- Reuse the existing staff-specific gates and private domain functions.
grant execute on function tw_identity.require_staff_output_transfer() to tw_attachment_http_owner;
grant select(output_reservation_id) on tw_identity.multipart_upload_sessions to tw_attachment_http_owner;
grant execute on function tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer) to tw_attachment_http_owner;
create function tw_attachment_http_private.staff_multipart_begin(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is null then raise exception 'Staff multipart scope required' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 perform tw_identity.require_staff_output_transfer();
 result:=tw_identity.multipart_begin_work(p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_staff_multipart_begin(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_begin(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;
alter function tw_attachment_http_private.staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),public.tw_attachment_http_staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),public.tw_attachment_http_staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) to tw_attachment_http_transfer;
grant execute on function tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.staff_multipart_work(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is null then raise exception 'Staff multipart scope required' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 perform tw_identity.require_staff_output_transfer();
 result:=tw_identity.multipart_scoped_work(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_kind,p_part,p_offset,p_bytes,p_sha1,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_staff_multipart_work(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_work(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_kind,p_part,p_offset,p_bytes,p_sha1,p_sha256) $f$;
alter function tw_attachment_http_private.staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),public.tw_attachment_http_staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),public.tw_attachment_http_staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) to tw_attachment_http_transfer;
grant execute on function tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.staff_multipart_record(p_manifest jsonb,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 if not exists(select 1 from tw_identity.multipart_upload_sessions where id=p_session and applicant_reservation_id is null and output_draft_id is not null and output_reservation_id is not null and transfer_attempt_id=p_attempt and object_id=p_object and destination_id=p_destination and binding_mode=p_mode and binding_fingerprint=p_fingerprint) or not exists(select 1 from jsonb_array_elements(p_manifest) m where m->>'destinationId'=p_destination::text and m->>'mode'=p_mode and m->>'fingerprint'=p_fingerprint) then raise exception 'Multipart evidence denied' using errcode='42501';end if;
 result:=tw_identity.multipart_record_evidence(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_staff_multipart_record(p_manifest jsonb,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_record(p_manifest,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256) $f$;
alter function tw_attachment_http_private.staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),public.tw_attachment_http_staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),public.tw_attachment_http_staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) to tw_attachment_http_transfer;
grant execute on function tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid) to tw_attachment_http_owner;
create function tw_attachment_http_private.staff_multipart_lookup(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is null then raise exception 'Staff multipart scope required' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 perform tw_identity.require_staff_output_transfer();
 result:=tw_identity.multipart_lookup_commit(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_staff_multipart_lookup(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_lookup(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session) $f$;
alter function tw_attachment_http_private.staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid),public.tw_attachment_http_staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid),public.tw_attachment_http_staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid) to tw_attachment_http_transfer;
grant execute on function tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) to tw_attachment_http_owner;
create function tw_attachment_http_private.staff_multipart_commit(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_generation text,p_bytes bigint,p_sha256 text,p_expires_ms bigint) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 if p_draft is null then raise exception 'Staff multipart scope required' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_actor_session);
 perform tw_identity.require_staff_output_transfer();
 result:=tw_identity.multipart_commit_verified(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_generation,p_bytes,p_sha256,p_expires_ms);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_staff_multipart_commit(p_actor uuid,p_actor_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_generation text,p_bytes bigint,p_sha256 text,p_expires_ms bigint) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_multipart_commit(p_actor,p_actor_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_generation,p_bytes,p_sha256,p_expires_ms) $f$;
alter function tw_attachment_http_private.staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint),public.tw_attachment_http_staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint),public.tw_attachment_http_staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) to tw_attachment_http_transfer;
commit;
