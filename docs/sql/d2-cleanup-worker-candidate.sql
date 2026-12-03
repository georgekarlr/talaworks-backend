-- After D2.5. Dedicated worker role; no login, scheduler, live provisioning.
begin;
create role tw_attachment_cleanup nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema tw_identity to tw_attachment_cleanup;
grant execute on function tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) to tw_attachment_cleanup;
commit;
