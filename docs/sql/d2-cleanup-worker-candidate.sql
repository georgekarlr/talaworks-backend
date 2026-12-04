-- After D2.5. Dedicated worker role; no login, scheduler, live provisioning.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled) then raise exception 'D2 worker requires all six gates disabled';end if;
 if exists(select 1 from pg_roles where rolname='tw_attachment_cleanup') then raise exception 'D2 cleanup role already exists';end if;
 if not exists(select 1 from pg_roles where rolname='tw_attachment_service' and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls) then raise exception 'D2 cleanup requires restricted transfer role';end if;
end $guard$;
create role tw_attachment_cleanup nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema tw_identity to tw_attachment_cleanup;
grant execute on function tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) to tw_attachment_cleanup;
-- Keep cleanup and transfer capabilities separate. No login or operational grants.
revoke all on function tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from public,anon,authenticated,tw_attachment_service;
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from service_role';
 end if;
 if not exists(select 1 from pg_roles where rolname='tw_attachment_cleanup' and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls) then raise exception 'D2 cleanup worker role attributes invalid';end if;
 if not has_schema_privilege('tw_attachment_cleanup','tw_identity','USAGE') or has_schema_privilege('tw_attachment_cleanup','tw_identity','CREATE') then raise exception 'D2 cleanup worker schema privileges invalid';end if;
 if exists(select 1 from pg_auth_members m join pg_roles a on a.oid=m.roleid join pg_roles b on b.oid=m.member where (a.rolname='tw_attachment_cleanup' and b.rolname<>'postgres') or b.rolname='tw_attachment_cleanup') then raise exception 'D2 cleanup worker unexpected membership';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if r<>'tw_attachment_cleanup' and pg_has_role(r,'tw_attachment_cleanup','MEMBER') then raise exception 'D2 cleanup worker membership exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and (not c.relrowsecurity and c.relkind in ('r','p') or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 cleanup worker private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_cleanup_target(uuid)'::regprocedure,'tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)'::regprocedure)) then raise exception 'D2 cleanup worker function allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 cleanup worker changed transfer role allowlist';end if;
 for f in select p.oid,p.proname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.oid in ('tw_identity.attachment_cleanup_target(uuid)'::regprocedure,'tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)'::regprocedure) loop
  if not f.prosecdef or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE') or has_function_privilege('tw_attachment_service',f.oid,'EXECUTE') or not has_function_privilege('tw_attachment_cleanup',f.oid,'EXECUTE') then raise exception 'D2 cleanup worker function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 cleanup worker service_role boundary failed: %',f.proname;end if;
  end if;
 end loop;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled) then raise exception 'D2 cleanup worker requires all six gates disabled';end if;
end $guard$;
commit;
