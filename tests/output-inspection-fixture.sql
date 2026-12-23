-- Synthetic current session and machine registry. No external login or proof secrets.
create schema auth;
create schema tw_attachment_http_private;
create function auth.jwt() returns jsonb language sql stable as $$
 select current_setting('request.jwt.claims',true)::jsonb
$$;
create table tw_attachment_http_private.registry(subject uuid primary key);
alter table tw_identity.principals add column state text default 'active';
