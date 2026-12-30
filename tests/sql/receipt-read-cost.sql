-- Run on the QA project in the same release as the receipt read changes.
-- Compare the two known QA organizations, including the read-only memberships.
-- Missing inputs fail the test. The transaction keeps all fixtures disposable.
begin;
set local statement_timeout='12s';
create temporary table qa_receipt_subjects on commit drop as select o.id as org,m.principal_id as actor, o.owner_id=m.principal_id as owner
 from tw_identity.memberships m join tw_identity.organizations o on o.id=m.org_id
 where o.status='active' and m.status='active' and o.name in ('TalaWorks Staff QA','TalaWorks Isolation QA');
create temporary table qa_receipt_original on commit drop as
 select *,tw_identity.org_projection(org,actor) original from qa_receipt_subjects;
create temporary table qa_receipt_acl on commit drop as
 select p.oid,p.proowner,p.proacl,p.proconfig,p.prosecdef,p.provolatile
 from pg_proc p where p.oid in ('tw_identity.bootstrap()'::regprocedure,'tw_billing_private.subscription_summary_v1(uuid,uuid)'::regprocedure,'tw_identity.org_projection(uuid,uuid)'::regprocedure,'tw_identity.data_staff_detail(uuid,uuid,uuid)'::regprocedure);
do $check$
declare
 record_count int; denied int:=0; q record; t jsonb;
begin
 select count(*) into record_count from qa_receipt_original;
 if record_count<>4 or (select count(*) from qa_receipt_original where owner)<>2 then
   raise exception 'QA org fixtures are incomplete';end if;
 if (select count(*) from qa_receipt_acl)<>4 or exists(
    select 1 from qa_receipt_acl b left join pg_proc p on p.oid=b.oid
    where (p.proowner,p.proacl,p.proconfig,p.prosecdef,p.provolatile)
       is distinct from (b.proowner,b.proacl,b.proconfig,b.prosecdef,b.provolatile)
 ) then raise exception 'Function properties changed';end if;
 for q in select * from qa_receipt_original loop
   t:=tw_identity.org_projection(q.org,q.actor);
   if t is distinct from q.original or t->'subscription'->>'access' is distinct from tw_billing_private.access_v1(q.org,q.actor)
     then raise exception 'Changed QA projection';end if;
   if not q.owner and jsonb_array_length(t->'memberships')<>1 then raise exception 'Unexpected roster'; end if;
   begin
     perform tw_identity.org_projection(q.org,gen_random_uuid());
     raise exception 'Nonmember unexpectedly admitted';
   exception when insufficient_privilege then denied:=denied+1;end;
 end loop;
 begin
   perform tw_identity.bootstrap();
   raise exception 'Session required';
 exception when insufficient_privilege then denied:=denied+1;end;
 begin
   perform tw_identity.data_staff_detail(gen_random_uuid(),gen_random_uuid(),gen_random_uuid());
   raise exception 'Staff session required';
 exception when insufficient_privilege then denied:=denied+1;end;
 if denied<>6 then raise exception 'Authorization assertions incomplete'; end if;
end $check$;
-- Exercise the bootstrap body on fabricated records in private transaction-local
-- tables only. No production user, token, claims, identity or session is altered.
create temporary table qa_users(id uuid primary key,email text,email_confirmed_at timestamptz) on commit drop;
create temporary table qa_sessions(id uuid primary key,user_id uuid,created_at timestamptz) on commit drop;
create temporary table qa_principals(id uuid primary key,state text default 'active',created_at timestamptz default now()) on commit drop;
create temporary table qa_identities(
 id uuid default gen_random_uuid() primary key,principal_id uuid,issuer text,subject text,kind text,
 status text default 'active',verified_at timestamptz,unique(issuer,subject)
) on commit drop;
create temporary table qa_registry(subject uuid primary key) on commit drop;
create temporary table qa_input(subject uuid,sid uuid) on commit drop;
insert into qa_input values(gen_random_uuid(),gen_random_uuid());
insert into qa_users select subject,'fixture@example.invalid',now() from qa_input;
insert into qa_sessions select sid,subject,now() from qa_input;
create function pg_temp.qa_actor() returns uuid language sql stable as 'select subject from pg_temp.qa_input';
create function pg_temp.qa_claims() returns jsonb language sql stable as
 $$select jsonb_build_object('session_id',sid) from pg_temp.qa_input$$;
-- Copy the reviewed procedure into the disposable schema and use the fixture
-- dependencies, without changing the production implementation or grants.
do $fixture$
declare src text;
begin
 select p.prosrc into strict src from pg_proc p where p.oid='tw_identity.bootstrap()'::regprocedure;
 src:=replace(replace(src,'tw_identity.actor()','pg_temp.qa_actor()'),'auth.jwt()','pg_temp.qa_claims()');
 src:=replace(src,'tw_attachment_http_private.registry','pg_temp.qa_registry');
 src:=replace(replace(src,'auth.users','pg_temp.qa_users'),'auth.sessions','pg_temp.qa_sessions');
 src:=replace(replace(src,'tw_identity.principals','pg_temp.qa_principals'),'tw_identity.identities','pg_temp.qa_identities');
 if src ~ '(tw_identity[.]|auth[.]|tw_attachment_http_private[.])' then raise exception 'Unmapped fixture dependency'; end if;
 execute format('create function pg_temp.qa_bootstrap() returns jsonb language plpgsql security invoker set search_path = %L as %L','',''||src);
end $fixture$;
do $test$
declare first_login jsonb; restored jsonb; n int:=0;
begin
 first_login:=pg_temp.qa_bootstrap();
 if (select count(*) from qa_principals)<>1 or (select count(*) from qa_identities)<>1
    or first_login#>>'{principal,primaryEmail}' is distinct from 'fixture@example.invalid'
    or first_login#>>'{session,sessionId}' is distinct from (select sid::text from qa_input)
    then raise exception 'First sign-in failed';end if;
 -- Reject even an attempted insert on the returning path.
 execute 'create function pg_temp.no_write() returns trigger language plpgsql as ''begin raise exception ''''Unexpected write'''';end''';
 create trigger no_insert before insert or update on qa_identities for each row execute function pg_temp.no_write();
 create trigger no_insert before insert or update on qa_principals for each row execute function pg_temp.no_write();
 restored:=pg_temp.qa_bootstrap();
 if restored is distinct from first_login then raise exception 'Restored identity mismatch';end if;
 drop trigger no_insert on qa_identities;
 drop trigger no_insert on qa_principals;
 update qa_principals set state='inactive';
 begin perform pg_temp.qa_bootstrap(); exception when insufficient_privilege then n:=n+1;end;
 update qa_principals set state='active';
 update qa_identities set status='inactive';
 begin perform pg_temp.qa_bootstrap(); exception when no_data_found then n:=n+1;end;
 update qa_identities set status='active';
 insert into qa_registry select subject from qa_input;
 begin perform pg_temp.qa_bootstrap(); exception when insufficient_privilege then n:=n+1;end;
 delete from qa_registry;
 update qa_input set sid=gen_random_uuid();
 begin perform pg_temp.qa_bootstrap(); exception when no_data_found then n:=n+1;end;
 if n<>4 then raise exception 'Account guard failure';end if;
end $test$;

select 'ok' as receipt_path;
rollback;
