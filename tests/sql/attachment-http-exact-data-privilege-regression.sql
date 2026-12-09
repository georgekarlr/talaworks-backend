-- Disposable fixture only. Fixed expectations independent of observed ACLs.
-- This covers direct data access, not transitive definer execution, hosted
-- Auth configuration, all database objects, or production migration parity.
\set ON_ERROR_STOP on
begin;
do $$begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
end $$;
create temp table data_expected(role_name text,relation_name text,columns text[],policy_name text,primary key(role_name,relation_name)) on commit drop;
insert into data_expected values
 ('tw_attachment_http_owner','tw_attachment_http_private.registry',string_to_array('purpose,subject,enabled',','),'http_owner_registry_read'),
 ('tw_attachment_http_owner','auth.users',string_to_array('id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at',','),'http_owner_users_read'),
 ('tw_attachment_http_owner','auth.sessions',string_to_array('id,user_id,created_at,not_after',','),'http_owner_sessions_read'),
 ('tw_attachment_http_owner','tw_identity.principals',string_to_array('id,state',','),'http_owner_principals_read'),
 ('tw_attachment_http_owner','tw_identity.attachment_reservations',string_to_array('id,submission_id,destination_id,object_id',','),'http_owner_reservations_read'),
 ('tw_attachment_http_owner','tw_identity.data_intake_gate',string_to_array('singleton,enabled,processing_enabled,attachment_planning_enabled,attachment_reservations_enabled,attachment_transfers_enabled,attachment_cleanup_enabled,file_lifecycle_enabled',','),'http_owner_gate_read'),
 ('tw_attachment_http_owner','tw_identity.multipart_upload_sessions',string_to_array('id,applicant_reservation_id,output_draft_id,transfer_attempt_id,object_id,destination_id,binding_mode,binding_fingerprint,output_reservation_id',','),'http_owner_multipart_read'),
 ('tw_attachment_http_owner','tw_identity.approval_output_drafts',string_to_array('id,submission_id',','),'http_owner_output_draft_read'),
 ('tw_attachment_http_owner','tw_identity.approval_output_reservations',string_to_array('id,draft_id,destination_id,attempt_id,object_id,released_at',','),'http_owner_output_reservation_read'),
 ('tw_attachment_http_guard_owner','tw_attachment_http_private.registry',string_to_array('purpose,subject,enabled',','),'http_guard_registry_read'),
 ('tw_attachment_http_guard_owner','auth.users',string_to_array('id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at',','),'http_guard_users_read'),
 ('tw_attachment_http_guard_owner','auth.sessions',string_to_array('id,user_id,created_at,not_after',','),'http_guard_sessions_read'),
 ('tw_attachment_http_guard_owner','tw_identity.principals',string_to_array('id',','),'http_guard_principals_read'),
 ('tw_attachment_http_hook_owner','tw_attachment_http_private.registry',string_to_array('purpose,subject,enabled',','),'http_hook_registry_read'),
 ('tw_attachment_http_hook_owner','auth.users',string_to_array('id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at',','),'http_hook_users_read'),
 ('tw_attachment_http_hook_owner','tw_identity.principals',string_to_array('id',','),'http_hook_principals_read');
create function pg_temp.assert_machine_data_boundary() returns void language plpgsql as $t$
declare r text; s record; c record; a record; x record; p record; expected boolean; permitted boolean; candidate oid; role_id oid;
 roles text[]:=array['tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner','supabase_auth_admin'];
begin
 if (select count(*) from data_expected)<>16 then raise exception 'Data matrix coverage';end if;
 -- Resolve every expected relation, column and policy even if removed.
 for x in select * from data_expected loop
  candidate:=to_regclass(x.relation_name)::oid;
  if candidate is null then raise exception 'Data matrix missing relation %',x.relation_name;end if;
  if not exists(select 1 from pg_class where oid=candidate and relrowsecurity) then raise exception 'Data matrix RLS %',x.relation_name;end if;
  if exists(select 1 from unnest(x.columns) expected_column where not exists(select 1 from pg_attribute where attrelid=candidate and attnum>0 and not attisdropped and attname=expected_column)) then raise exception 'Data matrix missing column %',x.relation_name;end if;
  select oid into role_id from pg_roles where rolname=x.role_name;
  if not exists(select 1 from pg_policy where polrelid=candidate and polname=x.policy_name and polcmd='r' and polpermissive and polroles=array[role_id] and pg_get_expr(polqual,polrelid)='true' and polwithcheck is null) then raise exception 'Data matrix policy %',x.policy_name;end if;
 end loop;
 foreach r in array roles loop
  if not exists(select 1 from pg_roles where rolname=r) then raise exception 'Data matrix missing role %',r;end if;
  if has_database_privilege(r,current_database(),'CREATE') then raise exception 'Data matrix database create %',r;end if;
  for s in select oid,nspname from pg_namespace where nspname in ('public','tw_identity','auth','tw_attachment_http_private') loop
   expected:=case s.nspname when 'public' then true when 'tw_attachment_http_private' then true when 'tw_identity' then r in ('tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') when 'auth' then r in ('tw_attachment_http_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') else false end;
   if has_schema_privilege(r,s.oid,'USAGE') is distinct from expected then raise exception 'Data matrix schema usage % %',r,s.nspname;end if;
   if has_schema_privilege(r,s.oid,'CREATE,USAGE WITH GRANT OPTION') or has_schema_privilege(r,s.oid,'CREATE WITH GRANT OPTION') then raise exception 'Data matrix schema create/delegation % %',r,s.nspname;end if;
  end loop;
  for c in select t.oid,t.relname,n.nspname,t.relkind,t.relowner from pg_class t join pg_namespace n on n.oid=t.relnamespace where n.nspname in ('tw_identity','auth','tw_attachment_http_private') and t.relkind in ('r','p','v','m','f','S') loop
   if pg_get_userbyid(c.relowner)=r then raise exception 'Data matrix relation owner % %',r,c.relname;end if;
   if c.relkind='S' then
    if has_sequence_privilege(r,c.oid,'USAGE,SELECT,UPDATE') then raise exception 'Data matrix sequence grant % %',r,c.relname;end if;
    continue;
   end if;
   if has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') then raise exception 'Data matrix table grant % %.%',r,c.nspname,c.relname;end if;
   for a in select attnum,attname from pg_attribute where attrelid=c.oid and attnum>0 and not attisdropped loop
    select exists(select 1 from data_expected e where e.role_name=r and to_regclass(e.relation_name)::oid=c.oid and a.attname=any(e.columns)) into permitted;
    if has_column_privilege(r,c.oid,a.attnum,'SELECT') is distinct from permitted then raise exception 'Data matrix column select % %.%.%',r,c.nspname,c.relname,a.attname;end if;
    if has_column_privilege(r,c.oid,a.attnum,'INSERT,UPDATE,REFERENCES,SELECT WITH GRANT OPTION') then raise exception 'Data matrix column write/delegation % %.%.%',r,c.nspname,c.relname,a.attname;end if;
   end loop;
   -- Reject other policies applicable to these roles, including PUBLIC
   -- and indirect memberships. Exact named policies above are read-only.
   select oid into role_id from pg_roles where rolname=r;
   for p in select * from pg_policy where polrelid=c.oid loop
    if exists(select 1 from unnest(p.polroles) target_role where case when target_role=0 then true else pg_has_role(role_id,target_role,'MEMBER') end)
       and not exists(select 1 from data_expected e where e.role_name=r and to_regclass(e.relation_name)::oid=c.oid and e.policy_name=p.polname)
    then raise exception 'Data matrix unexpected policy % %',r,p.polname;end if;
   end loop;
  end loop;
 end loop;
 -- The real-domain fixture starts with every gate off and no registered
 -- machines. This does NOT prescribe disabling existing hosted user gates.
 if exists(select 1 from tw_attachment_http_private.registry) then raise exception 'Data matrix registry not empty';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or exists(select 1 from tw_identity.data_intake_gate g cross join lateral jsonb_each(to_jsonb(g)) j where j.key<>'singleton' and jsonb_typeof(j.value)='boolean' and j.value<>'false'::jsonb) then raise exception 'Data matrix gate enabled';end if;
 if exists(select 1 from pg_roles where rolname in ('tw_attachment_http_transfer','tw_attachment_http_cleanup') and pg_has_role('authenticator',oid,'MEMBER')) then raise exception 'Data matrix machine membership active';end if;
end $t$;
select pg_temp.assert_machine_data_boundary();
-- Verify default registry state with a synthetic row, then remove by
-- rollback-only subtransaction. No external identity is created.
do $t$begin
 begin
  insert into tw_attachment_http_private.registry(purpose,subject) values('transfer','10000000-0000-4000-8000-000000000011');
  if not exists(select 1 from tw_attachment_http_private.registry where purpose='transfer' and enabled=false) then raise exception 'Registry default not disabled';end if;
  raise exception 'Expected rollback of registry default check' using errcode='P0002';
 exception when no_data_found then
  if sqlerrm<>'Expected rollback of registry default check' then raise;end if;
 end;
end $t$;
-- Simulate drift; require the specific matrix error and rollback each change.
do $t$begin
 begin
  grant select on tw_identity.attachment_reservations to tw_attachment_http_cleanup_owner;
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected table drift';
 exception when raise_exception then if sqlerrm not like 'Data matrix table grant %' then raise;end if;
 end;
 begin
  grant select(id) on tw_identity.attachment_reservations to tw_attachment_http_guard_owner;
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected column drift';
 exception when raise_exception then if sqlerrm not like 'Data matrix column select %' then raise;end if;
 end;
 begin
  grant update(enabled) on tw_attachment_http_private.registry to tw_attachment_http_guard_owner;
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected write drift';
 exception when raise_exception then if sqlerrm not like 'Data matrix column write/delegation %' then raise;end if;
 end;
 begin
  grant create on schema tw_attachment_http_private to tw_attachment_http_transfer;
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected schema drift';
 exception when raise_exception then if sqlerrm not like 'Data matrix schema create/delegation %' then raise;end if;
 end;
 begin
  alter policy http_guard_registry_read on tw_attachment_http_private.registry using (false);
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected policy drift';
 exception when raise_exception then if sqlerrm not like 'Data matrix policy %' then raise;end if;
 end;
 begin
  create policy fixture_unexpected_public_read on tw_attachment_http_private.registry for select to public using (true);
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected public policy';
 exception when raise_exception then if sqlerrm not like 'Data matrix unexpected policy %' then raise;end if;
 end;
 begin
  alter table tw_attachment_http_private.registry disable row level security;
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected RLS drift';
 exception when raise_exception then if sqlerrm not like 'Data matrix RLS %' then raise;end if;
 end;
 begin
  insert into tw_attachment_http_private.registry(purpose,subject,enabled) values('cleanup','10000000-0000-4000-8000-000000000013',true);
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected registry drift';
 exception when raise_exception then if sqlerrm<>'Data matrix registry not empty' then raise;end if;
 end;
 begin
  update tw_identity.data_intake_gate set attachment_transfers_enabled=true where singleton;
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected gate drift';
 exception when raise_exception then if sqlerrm<>'Data matrix gate enabled' then raise;end if;
 end;
 begin
  grant tw_attachment_http_transfer to authenticator;
  perform pg_temp.assert_machine_data_boundary();raise exception 'Undetected membership drift';
 exception when raise_exception then if sqlerrm<>'Data matrix machine membership active' then raise;end if;
 end;
end $t$;
select pg_temp.assert_machine_data_boundary();
rollback;
select 'EXACT MACHINE DATA PRIVILEGE MATRIX AND DISABLED INSTALLATION PASSED' as result;
