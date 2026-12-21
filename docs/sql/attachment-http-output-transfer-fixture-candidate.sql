-- Disposable-only staff single-file transfer RPC candidate; no live migration.
begin;
do $$begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
end $$;
-- The non-bypass internal owner needs only the immutable scope columns.
-- Neither machine role receives relation, column or raw domain privileges.
grant select(id,submission_id) on tw_identity.approval_output_drafts to tw_attachment_http_owner;
grant select(id,draft_id,destination_id,attempt_id,object_id,released_at) on tw_identity.approval_output_reservations to tw_attachment_http_owner;
create policy http_owner_output_draft_read on tw_identity.approval_output_drafts for select to tw_attachment_http_owner using (true);
create policy http_owner_output_reservation_read on tw_identity.approval_output_reservations for select to tw_attachment_http_owner using (true);
create function tw_attachment_http_private.require_output_reservation(p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid) returns void
language plpgsql security invoker set search_path='' as $f$
begin
 if not exists(select 1 from tw_identity.approval_output_reservations r join tw_identity.approval_output_drafts d on d.id=r.draft_id where r.id=p_res and d.id=p_draft and d.submission_id=p_submission and r.destination_id=p_destination and r.attempt_id=p_attempt and r.object_id=p_object and r.released_at is null)
 or not exists(select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m where m->>'destinationId'=p_destination::text) then
  raise exception 'Output reservation denied' using errcode='42501';
 end if;
end $f$;
alter function tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.output_reserve(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);

 result:=tw_identity.service_reserve_output_attachment(p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_output_reserve(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_reserve(p_actor,p_session,p_manifest,p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256) $f$;
alter function tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text),public.tw_attachment_http_output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text),public.tw_attachment_http_output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text) to tw_attachment_http_transfer;
grant execute on function tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer) to tw_attachment_http_owner;
create function tw_attachment_http_private.output_claim(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);

 result:=tw_identity.service_claim_output_attachment(p_submission,p_draft,p_res,p_revision);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_output_claim(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_claim(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_revision) $f$;
alter function tw_attachment_http_private.output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer),public.tw_attachment_http_output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer),public.tw_attachment_http_output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer) to tw_attachment_http_transfer;
grant execute on function tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.output_commit_verified(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 perform tw_attachment_http_private.require_output_reservation(p_submission,p_draft,p_destination,p_res,p_attempt,p_object);
 result:=tw_identity.service_commit_verified_output(p_submission,p_draft,p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_output_commit_verified(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_commit_verified(p_actor,p_session,p_manifest,p_submission,p_draft,p_destination,p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime) $f$;
alter function tw_attachment_http_private.output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text),public.tw_attachment_http_output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text),public.tw_attachment_http_output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) to tw_attachment_http_transfer;
-- Late exact evidence is allowed with disabled transfer gates or revoked staff
-- session, but only with valid machine identity and matching physical binding.
-- The original restricted SQL login record wrapper is untouched.
grant execute on function tw_identity.record_output_stored(uuid,uuid,uuid,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.output_record_stored(p_manifest jsonb,p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns boolean
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true);
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_attachment_http_private.require_output_reservation(p_submission,p_draft,p_destination,p_res,p_attempt,p_object);
 perform tw_identity.record_output_stored(p_res,p_attempt,p_object,p_generation);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return true;
end $f$;
create function public.tw_attachment_http_output_record_stored(p_manifest jsonb,p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_record_stored(p_manifest,p_submission,p_draft,p_destination,p_res,p_attempt,p_object,p_generation) $f$;
alter function tw_attachment_http_private.output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text),public.tw_attachment_http_output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text),public.tw_attachment_http_output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text) to tw_attachment_http_transfer;
commit;
