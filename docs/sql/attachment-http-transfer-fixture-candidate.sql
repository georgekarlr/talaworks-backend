-- DISPOSABLE SQL FIXTURE CANDIDATE ONLY, NOT A LIVE MIGRATION.
-- Deliberate database-name guard. Never run on the hosted project.
begin;
do $guard$
begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
 if exists(select 1 from pg_roles where rolname in ('tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner')) then raise exception 'Candidate roles already exist';end if;
end $guard$;
create role tw_attachment_http_transfer nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role tw_attachment_http_cleanup nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role tw_attachment_http_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create schema tw_attachment_http_private;
revoke all on schema tw_attachment_http_private from public,anon,authenticated,service_role;
grant usage on schema tw_attachment_http_private to tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner;
grant usage on schema tw_identity,auth to tw_attachment_http_owner;
-- Explicit column privileges and role-specific RLS. Hosted auth schema ownership
-- and policy compatibility must be reviewed separately before a live migration.
create table tw_attachment_http_private.registry(
 purpose text primary key check(purpose in ('transfer','cleanup')),
 subject uuid not null unique,
 enabled boolean not null default false
);
alter table tw_attachment_http_private.registry enable row level security;
revoke all on tw_attachment_http_private.registry from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant select(purpose,subject,enabled) on tw_attachment_http_private.registry to tw_attachment_http_owner;
create policy http_owner_registry_read on tw_attachment_http_private.registry for select to tw_attachment_http_owner using (true);
grant select(id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at) on auth.users to tw_attachment_http_owner;
grant select(id,user_id,created_at,not_after) on auth.sessions to tw_attachment_http_owner;
grant select(id,state) on tw_identity.principals to tw_attachment_http_owner;
grant select(id,submission_id,destination_id,object_id) on tw_identity.attachment_reservations to tw_attachment_http_owner;
grant select(singleton,enabled,processing_enabled,attachment_planning_enabled,attachment_reservations_enabled,attachment_transfers_enabled,attachment_cleanup_enabled) on tw_identity.data_intake_gate to tw_attachment_http_owner;
create policy http_owner_users_read on auth.users for select to tw_attachment_http_owner using (true);
create policy http_owner_sessions_read on auth.sessions for select to tw_attachment_http_owner using (true);
create policy http_owner_principals_read on tw_identity.principals for select to tw_attachment_http_owner using (true);
create policy http_owner_reservations_read on tw_identity.attachment_reservations for select to tw_attachment_http_owner using (true);
create policy http_owner_gate_read on tw_identity.data_intake_gate for select to tw_attachment_http_owner using (true);
grant execute on function auth.jwt(),tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint),tw_identity.actor(),tw_identity.runtime_destination_configured(uuid),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.record_attachment_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.service_attachment_read_target(uuid,uuid) to tw_attachment_http_owner;
-- Machine claims derive from PostgREST's original verified request context.
-- No user-supplied identity parameter enters this guard. No membership grant
-- to authenticator is made here. Test harness grants it only in its own DB.
create function tw_attachment_http_private.machine_claims_ok(p_purpose text,c jsonb) returns boolean
language plpgsql security definer stable set search_path='' as $f$
declare r record; expected_role text; now_epoch bigint:=floor(extract(epoch from statement_timestamp()))::bigint;
begin
 if p_purpose not in ('transfer','cleanup') or p_purpose is null then return false;end if;
 expected_role:='tw_attachment_http_'||p_purpose;
 if session_user<>'authenticator' or current_setting('role',true) is distinct from expected_role then return false;end if;
 select m.subject,m.enabled,u.id as account_id,u.email is not null and u.email_confirmed_at is not null and not u.is_anonymous and u.deleted_at is null and (u.banned_until is null or u.banned_until<statement_timestamp()) as account_active,s.id as active_session,s.created_at is not null and (s.not_after is null or s.not_after>statement_timestamp()) as session_active
 into r from tw_attachment_http_private.registry m
 join auth.users u on u.id=m.subject
 join auth.sessions s on s.user_id=u.id and s.id::text=c->>'session_id'
 where m.purpose=p_purpose and m.subject::text=c->>'sub' and not exists(select 1 from tw_identity.principals p where p.id=m.subject);
 if not found then return false;end if;
 return tw_identity.attachment_http_claims_match(session_user,current_setting('role',true),expected_role,c,r.subject,r.active_session,r.enabled,r.account_active,r.session_active,now_epoch);
end $f$;
create function tw_attachment_http_private.machine_ok(p_purpose text) returns boolean
language sql stable security definer set search_path='' as $f$
 select tw_attachment_http_private.machine_claims_ok(p_purpose,auth.jwt())
$f$;
alter function tw_attachment_http_private.machine_claims_ok(text,jsonb) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.machine_claims_ok(text,jsonb) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- The validated machine context is checked BEFORE replacing local user claims.
-- Unlike the existing dedicated-SQL-login binder this private binder is only
-- reachable through fixed guarded RPCs. Existing SQL login guards unchanged.
create function tw_attachment_http_private.bind_manifest(p_manifest jsonb,p_record_only boolean) returns void
language plpgsql security invoker set search_path='' as $f$
declare item jsonb; ids uuid[]:='{}'; d uuid;
begin
 perform set_config('tw.runtime_destinations','[]',true);
 if p_manifest is null or jsonb_typeof(p_manifest)<>'array' then raise exception 'Manifest denied' using errcode='42501';end if;
 if jsonb_array_length(p_manifest) not between 1 and 32 then raise exception 'Manifest denied' using errcode='42501';end if;
 for item in select value from jsonb_array_elements(p_manifest) loop
  if jsonb_typeof(item)<>'object' then raise exception 'Manifest denied' using errcode='42501';end if;
  if (select array_agg(k order by k) from jsonb_object_keys(item) k) is distinct from array['destinationId','fingerprint','mode'] or
  jsonb_typeof(item->'destinationId') is distinct from 'string' or (item->>'destinationId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
  (item->>'mode' in ('talaworks_managed','byos')) is not true or jsonb_typeof(item->'fingerprint') is distinct from 'string' or (item->>'fingerprint') !~ '^[a-f0-9]{64}$' then raise exception 'Manifest denied' using errcode='42501';end if;
  d:=(item->>'destinationId')::uuid;
  if d=any(ids) or tw_identity.physical_binding_matches(d,item->>'mode',item->>'fingerprint') is distinct from true then raise exception 'Manifest denied' using errcode='42501';end if;
  ids:=array_append(ids,d);
 end loop;
 perform set_config('tw.runtime_destinations',p_manifest::text,true);
 if not p_record_only then
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then raise exception 'Runtime unavailable' using errcode='42501';end if;
  foreach d in array ids loop
   if tw_identity.runtime_destination_configured(d) is distinct from true then raise exception 'Runtime unavailable' using errcode='42501';end if;
  end loop;
 end if;
end $f$;
create function tw_attachment_http_private.bind_actor(p_actor uuid,p_session uuid) returns void
language plpgsql security invoker set search_path='' as $f$
begin
 if p_actor is null or p_session is null or exists(select 1 from tw_attachment_http_private.registry where subject=p_actor) or not exists(select 1 from tw_identity.principals where id=p_actor and state='active') or not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id where u.id=p_actor and s.id=p_session and u.deleted_at is null and u.email is not null and u.email_confirmed_at is not null and not u.is_anonymous and (u.banned_until is null or u.banned_until<statement_timestamp()) and s.created_at is not null and (s.not_after is null or s.not_after>statement_timestamp())) then raise exception 'Actor denied' using errcode='42501';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'session_id',p_session,'is_anonymous',false)::text,true);
 perform set_config('request.jwt.claim.sub',p_actor::text,true);
 if tw_identity.actor() is distinct from p_actor then raise exception 'Actor denied' using errcode='42501';end if;
end $f$;
create function tw_attachment_http_private.require_reservation(p_submission uuid,p_destination uuid,p_res uuid,p_object uuid) returns void
language plpgsql security invoker set search_path='' as $f$
begin
 if not exists(select 1 from tw_identity.attachment_reservations where id=p_res and submission_id=p_submission and destination_id=p_destination and object_id=p_object) or
 not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) m where m->>'destinationId'=p_destination::text) then raise exception 'Reservation denied' using errcode='42501';end if;
end $f$;
create function tw_attachment_http_private.reserve(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_reserve(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.reserve(p_actor,p_session,p_submission,p_manifest,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256) $f$;
alter function tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text),public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text) from public,anon,authenticated,service_role,tw_attachment_http_cleanup,tw_attachment_http_transfer;
grant execute on function tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text),public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text) to tw_attachment_http_transfer;
create function tw_attachment_http_private.claim(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_claim_attachment(p_submission,p_res,p_revision);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_claim(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_res uuid,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.claim(p_actor,p_session,p_submission,p_manifest,p_res,p_revision) $f$;
alter function tw_attachment_http_private.claim(uuid,uuid,uuid,jsonb,uuid,integer) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.claim(uuid,uuid,uuid,jsonb,uuid,integer),public.tw_attachment_http_claim(uuid,uuid,uuid,jsonb,uuid,integer) from public,anon,authenticated,service_role,tw_attachment_http_cleanup,tw_attachment_http_transfer;
grant execute on function tw_attachment_http_private.claim(uuid,uuid,uuid,jsonb,uuid,integer),public.tw_attachment_http_claim(uuid,uuid,uuid,jsonb,uuid,integer) to tw_attachment_http_transfer;
create function tw_attachment_http_private.record_stored(p_submission uuid,p_manifest jsonb,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns boolean
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 
 perform tw_attachment_http_private.require_reservation(p_submission,p_destination,p_res,p_object);
 perform tw_identity.record_attachment_stored(p_res,p_attempt,p_object,p_generation);result:=true;
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_record_stored(p_submission uuid,p_manifest jsonb,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.record_stored(p_submission,p_manifest,p_destination,p_res,p_attempt,p_object,p_generation) $f$;
alter function tw_attachment_http_private.record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text),public.tw_attachment_http_record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text) from public,anon,authenticated,service_role,tw_attachment_http_cleanup,tw_attachment_http_transfer;
grant execute on function tw_attachment_http_private.record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text),public.tw_attachment_http_record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text) to tw_attachment_http_transfer;
create function tw_attachment_http_private.commit_verified(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_destination uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 perform tw_attachment_http_private.require_reservation(p_submission,p_destination,p_res,p_object);
 result:=tw_identity.commit_verified_attachment(p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_commit_verified(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_destination uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.commit_verified(p_actor,p_session,p_submission,p_manifest,p_destination,p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime) $f$;
alter function tw_attachment_http_private.commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text),public.tw_attachment_http_commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) from public,anon,authenticated,service_role,tw_attachment_http_cleanup,tw_attachment_http_transfer;
grant execute on function tw_attachment_http_private.commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text),public.tw_attachment_http_commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) to tw_attachment_http_transfer;
create function tw_attachment_http_private.read_target(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_attachment uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_attachment_read_target(p_submission,p_attachment);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_read_target(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_attachment uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.read_target(p_actor,p_session,p_submission,p_manifest,p_attachment) $f$;
alter function tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid),public.tw_attachment_http_read_target(uuid,uuid,uuid,jsonb,uuid) from public,anon,authenticated,service_role,tw_attachment_http_cleanup,tw_attachment_http_transfer;
grant execute on function tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid),public.tw_attachment_http_read_target(uuid,uuid,uuid,jsonb,uuid) to tw_attachment_http_transfer;
alter function tw_attachment_http_private.machine_ok(text) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.bind_manifest(jsonb,boolean) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.bind_actor(uuid,uuid) owner to tw_attachment_http_owner;
alter function tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.machine_ok(text),tw_attachment_http_private.bind_manifest(jsonb,boolean),tw_attachment_http_private.bind_actor(uuid,uuid),tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
create function public.tw_attachment_http_transfer_probe() returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.machine_ok('transfer') $f$;
revoke all on function public.tw_attachment_http_transfer_probe() from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function public.tw_attachment_http_transfer_probe(),tw_attachment_http_private.machine_ok(text) to tw_attachment_http_transfer;
create function public.tw_attachment_http_cleanup_probe() returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.machine_ok('cleanup') $f$;
revoke all on function public.tw_attachment_http_cleanup_probe() from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function public.tw_attachment_http_cleanup_probe(),tw_attachment_http_private.machine_ok(text) to tw_attachment_http_cleanup;
-- Registry empty, no authenticator membership, no hook and no activation.
commit;
