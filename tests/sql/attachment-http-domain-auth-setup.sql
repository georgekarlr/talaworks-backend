-- Seed only a disposable copy of versioned domain SQL; no provider calls.
\set ON_ERROR_STOP on
do $$ begin if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;end $$;
create role authenticator login noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role service_role nologin noinherit;
create role supabase_auth_admin nologin noinherit;
grant anon,authenticated,service_role to authenticator;
alter table auth.users add column deleted_at timestamptz;
alter table auth.users enable row level security;
alter table auth.sessions enable row level security;
insert into auth.users(id,email,email_confirmed_at) values
('10000000-0000-4000-8000-000000000011','transfer@example.invalid',now()),
('10000000-0000-4000-8000-000000000013','cleanup@example.invalid',now());
insert into auth.sessions(id,user_id) values
('10000000-0000-4000-8000-000000000012','10000000-0000-4000-8000-000000000011'),
('10000000-0000-4000-8000-000000000014','10000000-0000-4000-8000-000000000013');
