-- Isolated stand-ins for domain operations. These do not test production domain SQL.
-- Reuses the auth fixture. No network, credentials, Supabase project or real objects.
create role authenticator login noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role service_role nologin noinherit;
create role tw_attachment_service nologin noinherit;
create role tw_attachment_cleanup nologin noinherit;
grant anon,authenticated,service_role to authenticator;
alter table auth.users add column deleted_at timestamptz;
alter table auth.users enable row level security;
alter table auth.sessions enable row level security;
create schema tw_identity;
revoke all on schema tw_identity from public,anon,authenticated,service_role;
create table tw_identity.principals(id uuid primary key,state text not null);
create table tw_identity.attachment_reservations(id uuid primary key,submission_id uuid not null,destination_id uuid not null,object_id uuid not null,applicant_id uuid not null);
create table tw_identity.data_intake_gate(singleton boolean primary key,enabled boolean,processing_enabled boolean,attachment_planning_enabled boolean,attachment_reservations_enabled boolean,attachment_transfers_enabled boolean,attachment_cleanup_enabled boolean);
create table tw_identity.fixture_evidence(reservation_id uuid primary key,generation text not null,committed boolean not null default false);
alter table tw_identity.principals enable row level security;
alter table tw_identity.attachment_reservations enable row level security;
alter table tw_identity.data_intake_gate enable row level security;
alter table tw_identity.fixture_evidence enable row level security;
insert into tw_identity.data_intake_gate values(true,true,true,true,true,true,true);
create function tw_identity.actor() returns uuid language plpgsql stable security definer set search_path='' as $f$
declare a uuid:=auth.uid();
begin
 if not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id where u.id=a and u.email is not null and u.email_confirmed_at is not null and not u.is_anonymous and u.deleted_at is null and (u.banned_until is null or u.banned_until<now()) and s.id::text=auth.jwt()->>'session_id' and (s.not_after is null or s.not_after>now())) then raise exception 'Actor denied' using errcode='42501';end if;
 return a;
end $f$;
create function tw_identity.physical_binding_matches(p_id uuid,p_mode text,p_fingerprint text) returns boolean language sql stable security definer set search_path='' as $f$
 select p_id='10000000-0000-4000-8000-000000000004'::uuid and p_mode='talaworks_managed' and p_fingerprint=repeat('b',64)
$f$;
create function tw_identity.runtime_destination_configured(p_id uuid) returns boolean language sql stable security definer set search_path='' as $f$
 select exists(select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m where m->>'destinationId'=p_id::text and tw_identity.physical_binding_matches(p_id,m->>'mode',m->>'fingerprint'))
$f$;
create function tw_identity.service_reserve_attachment(p_submission uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb language plpgsql security definer set search_path='' as $f$
declare r tw_identity.attachment_reservations%rowtype;
begin
 select * into r from tw_identity.attachment_reservations where submission_id=p_submission and applicant_id=tw_identity.actor();
 if not found or not tw_identity.runtime_destination_configured(r.destination_id) then raise exception 'Scope denied' using errcode='42501';end if;
 if p_revision<>1 then raise exception 'Revision conflict' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'submissionId',p_submission,'slotId',p_slot,'bytes',p_bytes,'mime',p_mime);
end $f$;
create function tw_identity.service_claim_attachment(p_submission uuid,p_res uuid,p_revision integer) returns jsonb language plpgsql security definer set search_path='' as $f$
declare r tw_identity.attachment_reservations%rowtype;
begin
 select * into r from tw_identity.attachment_reservations where id=p_res and submission_id=p_submission and applicant_id=tw_identity.actor();
 if not found or not tw_identity.runtime_destination_configured(r.destination_id) then raise exception 'Scope denied' using errcode='42501';end if;
 if p_revision<>1 then raise exception 'Revision conflict' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'destinationId',r.destination_id,'objectId',r.object_id,'draftRevision',p_revision);
end $f$;
create function tw_identity.record_attachment_stored(p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns void language plpgsql security definer set search_path='' as $f$
begin
 if p_attempt<>'10000000-0000-4000-8000-000000000009'::uuid or not exists(select 1 from tw_identity.attachment_reservations where id=p_res and object_id=p_object) then raise exception 'Unknown attempt' using errcode='40001';end if;
 insert into tw_identity.fixture_evidence values(p_res,p_generation,false);
end $f$;
create function tw_identity.commit_verified_attachment(p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb language plpgsql security definer set search_path='' as $f$
declare r tw_identity.attachment_reservations%rowtype;
begin
 select * into r from tw_identity.attachment_reservations where id=p_res and object_id=p_object and applicant_id=tw_identity.actor();
 if not found or not tw_identity.runtime_destination_configured(r.destination_id) then raise exception 'Scope denied' using errcode='42501';end if;
 update tw_identity.fixture_evidence set committed=true where reservation_id=p_res and generation=p_generation and not committed;
 if not found then raise exception 'Evidence mismatch' using errcode='40001';end if;
 -- Simulate late domain failure after write, to verify transaction rollback.
 if p_revision<>1 or p_bytes<>42 or p_sha256<>repeat('a',64) or p_mime<>'application/pdf' then raise exception 'Evidence mismatch' using errcode='40001';end if;
 return jsonb_build_object('submissionId',r.submission_id,'revision',2,'bytes',p_bytes,'mime',p_mime);
end $f$;
create function tw_identity.service_attachment_read_target(p_submission uuid,p_attachment uuid) returns jsonb language plpgsql stable security definer set search_path='' as $f$
declare result jsonb;
begin
 select jsonb_build_object('submissionId',r.submission_id,'attachmentId',p_attachment,'destinationId',r.destination_id,'objectId',r.object_id,'generation',e.generation) into result from tw_identity.attachment_reservations r join tw_identity.fixture_evidence e on e.reservation_id=r.id where r.submission_id=p_submission and r.applicant_id=tw_identity.actor() and e.committed and tw_identity.runtime_destination_configured(r.destination_id);
 if not found then raise exception 'Scope denied' using errcode='42501';end if;
 return result;
end $f$;
revoke all on all functions in schema tw_identity from public,anon,authenticated,service_role;
grant usage on schema tw_identity to tw_attachment_service;
grant execute on function tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.record_attachment_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.service_attachment_read_target(uuid,uuid) to tw_attachment_service;
