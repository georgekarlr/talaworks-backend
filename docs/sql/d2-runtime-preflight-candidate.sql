-- After D2.7. Operator-only runtime preflight. No login creation or activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not coalesce((to_jsonb(data_intake_gate)->>'file_lifecycle_enabled')::boolean,false)) then raise exception 'D2 preflight requires all installed gates disabled';end if;
 if exists(select 1 from pg_roles where rolname='tw_attachment_api_login') then raise exception 'D2 preflight requires no operational login';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 then raise exception 'D2 preflight requires restricted attachment roles';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname='attachment_runtime_preflight') then raise exception 'D2 runtime preflight already exists';end if;
end $guard$;
create function tw_identity.attachment_runtime_preflight(p_destinations uuid[]) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare login_name text:=session_user; ok boolean;
begin
 if login_name<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit)) then return false;end if;
 if not pg_catalog.pg_has_role(login_name,'tw_attachment_service','MEMBER') or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_service') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER')) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then return false;end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then return false;end if;
 select count(*)=cardinality(p_destinations) into ok from tw_identity.attachment_destinations where id=any(p_destinations) and mode='talaworks_managed' and enabled and verified_at is not null;
 return coalesce(ok,false);
end $$;
revoke all on function tw_identity.attachment_runtime_preflight(uuid[]) from public,anon,authenticated,tw_attachment_cleanup;
grant execute on function tw_identity.attachment_runtime_preflight(uuid[]) to tw_attachment_service;
-- File lifecycle and download gates are independent; no public file activation or submit grant.
do $guard$
declare r text; f oid:='tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.attachment_runtime_preflight(uuid[]) from service_role';
 end if;
 if not exists(select 1 from pg_proc where oid=f and prosecdef) or not has_function_privilege('tw_attachment_service',f,'EXECUTE') then raise exception 'D2 preflight service permission invalid';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_cleanup','tw_attachment_service'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if r<>'tw_attachment_service' and has_function_privilege(r,f,'EXECUTE') then raise exception 'D2 preflight function exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 preflight relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 preflight auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>6 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,f)) then raise exception 'D2 preflight transfer allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_cleanup_target(uuid)'::regprocedure,'tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)'::regprocedure)) then raise exception 'D2 preflight cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not coalesce((to_jsonb(data_intake_gate)->>'file_lifecycle_enabled')::boolean,false)) then raise exception 'D2 preflight changed disabled gates';end if;
 if tw_identity.attachment_runtime_preflight(array[]::uuid[]) is distinct from false then raise exception 'D2 preflight must deny unconfigured runtime';end if;
end $guard$;
commit;
