-- Aggregate catalog evidence for comparing an isolated restore with its source.
-- No migration bodies, role passwords or customer fields are returned.
with relations as (
 select c.oid,n.nspname,c.relname,c.relkind,c.relowner,c.relrowsecurity,c.relforcerowsecurity,c.relacl
 from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where left(n.nspname,3)='tw_' and c.relkind in ('r','p')
), roles as (
 select oid,rolname,rolsuper,rolinherit,rolcreaterole,rolcreatedb,rolcanlogin,rolreplication,rolbypassrls
 from pg_roles where left(rolname,3)='tw_' or rolname in ('postgres','anon','authenticated','authenticator','service_role')
), entries as (
 select jsonb_build_array('relation',nspname,relname,relkind,relowner::regrole::text,
  relrowsecurity,relforcerowsecurity,relacl::text) item from relations
 union all
 select jsonb_build_array('column',r.nspname,r.relname,a.attname,format_type(a.atttypid,a.atttypmod),
  a.attnotnull,a.attidentity,a.attgenerated,a.attacl::text)
 from relations r join pg_attribute a on a.attrelid=r.oid where a.attnum>0 and not a.attisdropped
 union all
 select jsonb_build_array('policy',r.nspname,r.relname,p.polname,p.polcmd,p.polpermissive,
  array(select id::regrole::text from unnest(p.polroles) id order by 1),
  pg_get_expr(p.polqual,r.oid),pg_get_expr(p.polwithcheck,r.oid))
 from relations r join pg_policy p on p.polrelid=r.oid
 union all
 select jsonb_build_array('constraint',r.nspname,r.relname,c.conname,c.convalidated,pg_get_constraintdef(c.oid))
 from relations r join pg_constraint c on c.conrelid=r.oid
 union all
 select jsonb_build_array('trigger',r.nspname,r.relname,t.tgenabled,pg_get_triggerdef(t.oid))
 from relations r join pg_trigger t on t.tgrelid=r.oid where not t.tgisinternal
 union all
 select jsonb_build_array('index',r.nspname,r.relname,i.indisvalid,i.indisready,pg_get_indexdef(i.indexrelid))
 from relations r join pg_index i on i.indrelid=r.oid
 union all
 select jsonb_build_array('routine',n.nspname,p.proname,oidvectortypes(p.proargtypes),p.prorettype::regtype::text,
  p.proowner::regrole::text,p.proacl::text,p.prosecdef,p.provolatile,p.proconfig,p.proretset,md5(p.prosrc))
 from pg_proc p join pg_namespace n on p.pronamespace=n.oid
 where left(n.nspname,3)='tw_' or (n.nspname='public' and left(p.proname,3)='tw_')
 union all
 select jsonb_build_array('role',to_jsonb(r)-'oid') from roles r
 union all
 select jsonb_build_array('membership',m.roleid::regrole::text,m.member::regrole::text,
  m.grantor::regrole::text,m.admin_option,m.inherit_option,m.set_option)
 from pg_auth_members m where m.roleid in (select oid from roles) or m.member in (select oid from roles)
 union all
 select jsonb_build_array('schema',nspname,nspowner::regrole::text,nspacl::text)
 from pg_namespace where left(nspname,3)='tw_'
)
select current_setting('server_version_num')::int as server_version,
 (select count(*)::int from supabase_migrations.schema_migrations) as migrations,
 (select max(version) from supabase_migrations.schema_migrations) as latest,
 (select md5(string_agg(jsonb_build_array(version,name)::text,',' order by version collate "C"))
   from supabase_migrations.schema_migrations) as migration_digest,
 exists(select from pg_class c join pg_namespace n on n.oid=c.relnamespace
   where c.relkind in ('r','p') and (left(n.nspname,3)='tw_' or
    (n.nspname='auth' and c.relname in ('users','sessions')) or
    (n.nspname='supabase_migrations' and c.relname='schema_migrations'))
    and row_security_active(c.oid)) as filtered,
 (select count(*)::int from relations) as tables,
 (select count(*)::int from relations where not relrowsecurity) as without_rls,
 (select encode(sha256(convert_to(string_agg(item::text,',' order by item::text collate "C"),'UTF8')),'hex')
   from entries) as catalog_digest;
