-- Only in the temporary PostgreSQL test cluster after the legacy checks.
create schema extensions;
create extension pgcrypto with schema extensions;
create role authenticator noinherit;
grant authenticated to authenticator;
grant usage on schema tw_identity to authenticated;
alter table tw_identity.organizations add column status text default 'active', add column owner_id uuid;
create table tw_identity.memberships(org_id uuid,principal_id uuid,status text,primary key(org_id,principal_id));
alter table tw_identity.attachment_reservations
 add column id uuid primary key default gen_random_uuid(),add column org_id uuid,add column cleanup_key uuid,
 add column cleanup_requested_at timestamptz,add column submission_id uuid,add column object_id uuid,
 add column release_reason text;
alter table tw_identity.multipart_upload_sessions add column object_id uuid;
alter table tw_identity.storage_attempts_v2 rename to fixture_legacy_attempts;
create table public.bindings(destination uuid primary key, fingerprint text);
create function tw_identity.physical_binding_matches(uuid,text,text) returns boolean language sql stable as $$
 select $2='talaworks_managed' and exists(select from public.bindings where destination=$1 and fingerprint=$3)
$$;

-- Also exercise the current applicant finalizer against the shared guards.
alter table tw_identity.attachment_reservations add column group_id uuid,add column applicant_id uuid,
 add column expected_mime text,add column expected_sha256 text;
alter table tw_identity.multipart_upload_sessions add column applicant_reservation_id uuid;
create table tw_identity.attachment_transfer_attempts(reservation_id uuid,attempt_id uuid,state text,generation text);
create table tw_identity.committed_attachments(reservation_id uuid,id uuid);
