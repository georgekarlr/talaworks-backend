-- DISPOSABLE FIXTURE ONLY. Not a production migration.
-- Apply after all HTTP operation fixture families, before regressions.
-- Keep the existing fixture owner for transfer; split cleanup, identity
-- validation and Auth issuance. Existing canonical owners remain unchanged.
begin;
do $$begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
 if exists(select 1 from pg_roles where rolname in ('tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner')) then raise exception 'Owner overlay already installed';end if;
 if exists(select 1 from tw_attachment_http_private.registry) then raise exception 'Fixture registry must be empty';end if;
end $$;
create role tw_attachment_http_cleanup_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role tw_attachment_http_guard_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role tw_attachment_http_hook_owner nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema tw_attachment_http_private,tw_identity to tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
grant usage on schema auth to tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Exact cleanup operations and their direct canonical dependencies.
alter function tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text) from tw_attachment_http_owner;
alter function tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text) from tw_attachment_http_owner;
alter function tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text) from tw_attachment_http_owner;
alter function tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text) from tw_attachment_http_owner;
alter function tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.multipart_begin_cleanup(uuid,uuid,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.multipart_begin_cleanup(uuid,uuid,text,text) from tw_attachment_http_owner;
alter function tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from tw_attachment_http_owner;
alter function tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.multipart_recovery_target(uuid,uuid,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.multipart_recovery_target(uuid,uuid,text,text) from tw_attachment_http_owner;
alter function tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from tw_attachment_http_owner;
alter function tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) owner to tw_attachment_http_cleanup_owner;
grant execute on function tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from tw_attachment_http_owner;

-- Identity-only guard. No canonical storage mutation grant.
grant select(purpose,subject,enabled) on tw_attachment_http_private.registry to tw_attachment_http_guard_owner;
grant select(id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at) on auth.users to tw_attachment_http_guard_owner;
grant select(id,user_id,created_at,not_after) on auth.sessions to tw_attachment_http_guard_owner;
grant select(id) on tw_identity.principals to tw_attachment_http_guard_owner;
create policy http_guard_registry_read on tw_attachment_http_private.registry for select to tw_attachment_http_guard_owner using (true);
create policy http_guard_users_read on auth.users for select to tw_attachment_http_guard_owner using (true);
create policy http_guard_sessions_read on auth.sessions for select to tw_attachment_http_guard_owner using (true);
create policy http_guard_principals_read on tw_identity.principals for select to tw_attachment_http_guard_owner using (true);
grant execute on function auth.jwt(),tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint) to tw_attachment_http_guard_owner;
alter function tw_attachment_http_private.machine_claims_ok(text,jsonb) owner to tw_attachment_http_guard_owner;
alter function tw_attachment_http_private.machine_ok(text) owner to tw_attachment_http_guard_owner;
-- Original transfer owner needs the nested claims guard for lifecycle
-- preflight; cleanup needs only machine_ok. Caller-role probe ACL unchanged.
grant execute on function tw_attachment_http_private.machine_claims_ok(text,jsonb),tw_attachment_http_private.machine_ok(text) to tw_attachment_http_owner;
grant execute on function tw_attachment_http_private.machine_ok(text) to tw_attachment_http_cleanup_owner;
revoke execute on function tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint) from tw_attachment_http_owner;

-- Hook reads only account and registry/principal identity. No storage or
-- session table grants; existing fixture hook semantics unchanged.
grant select(purpose,subject,enabled) on tw_attachment_http_private.registry to tw_attachment_http_hook_owner;
grant select(id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at) on auth.users to tw_attachment_http_hook_owner;
grant select(id) on tw_identity.principals to tw_attachment_http_hook_owner;
create policy http_hook_registry_read on tw_attachment_http_private.registry for select to tw_attachment_http_hook_owner using (true);
create policy http_hook_users_read on auth.users for select to tw_attachment_http_hook_owner using (true);
create policy http_hook_principals_read on tw_identity.principals for select to tw_attachment_http_hook_owner using (true);
alter function tw_attachment_http_private.issue_machine_claims(jsonb) owner to tw_attachment_http_hook_owner;
-- No authenticator memberships, active registry entries or hook registration.
commit;
