-- Disposable-only multipart cleanup/recovery machine boundary. No live migration.
begin;
do $$begin if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;end $$;
-- The established domain functions enforce cleanup gates, ledger, physical
-- binding, durable absence and lock order. No actor substitution or intake gate.
grant execute on function tw_identity.multipart_begin_cleanup(uuid,uuid,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.multipart_cleanup_begin(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_begin_cleanup(p_session,p_destination,p_fingerprint,p_mode);
end $f$;
create function public.tw_attachment_http_multipart_cleanup_begin(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_cleanup_begin(p_session,p_destination,p_fingerprint,p_mode) $f$;
alter function tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text),public.tw_attachment_http_multipart_cleanup_begin(uuid,uuid,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text),public.tw_attachment_http_multipart_cleanup_begin(uuid,uuid,text,text) to tw_attachment_http_cleanup;
grant execute on function tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.multipart_cleanup_absent(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_record_cleanup_absent(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind);
end $f$;
create function public.tw_attachment_http_multipart_cleanup_absent(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_cleanup_absent(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind) $f$;
alter function tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text),public.tw_attachment_http_multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text),public.tw_attachment_http_multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) to tw_attachment_http_cleanup;
grant execute on function tw_identity.multipart_recovery_target(uuid,uuid,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.multipart_recovery_target(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_recovery_target(p_session,p_destination,p_fingerprint,p_mode);
end $f$;
create function public.tw_attachment_http_multipart_recovery_target(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_recovery_target(p_session,p_destination,p_fingerprint,p_mode) $f$;
alter function tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text),public.tw_attachment_http_multipart_recovery_target(uuid,uuid,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text),public.tw_attachment_http_multipart_recovery_target(uuid,uuid,text,text) to tw_attachment_http_cleanup;
grant execute on function tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.multipart_record_recovered(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_record_recovered(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256);
end $f$;
create function public.tw_attachment_http_multipart_record_recovered(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_record_recovered(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256) $f$;
alter function tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),public.tw_attachment_http_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),public.tw_attachment_http_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) to tw_attachment_http_cleanup;
grant execute on function tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.multipart_release_capacity(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.multipart_release_capacity(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind);
end $f$;
create function public.tw_attachment_http_multipart_release_capacity(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_release_capacity(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind) $f$;
alter function tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text),public.tw_attachment_http_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text),public.tw_attachment_http_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) to tw_attachment_http_cleanup;
commit;
