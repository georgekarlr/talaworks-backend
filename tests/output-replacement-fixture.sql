-- Only for the in-memory replacement rehearsal. Identity, destination,
-- session preflight and provider confirmation are synthetic.
create schema tw_identity;
create role anon;
create role authenticated;
create role service_role;
create role tw_attachment_service;
create role tw_attachment_cleanup;
create table tw_identity.principals(id uuid primary key);
create table tw_identity.organizations(id uuid primary key);
create table tw_identity.groups(org_id uuid,id uuid,status text,name text);
create table tw_identity.intake_rule_versions(org_id uuid,group_id uuid,version int,metadata_fields jsonb);
create table tw_identity.data_submissions(id uuid primary key,org_id uuid,group_id uuid,applicant_id uuid,revision int,rule_version int,status text,updated_at timestamptz);
create table tw_identity.data_case_workflow(submission_id uuid primary key,state text,decision text,closed_at timestamptz);
create table tw_identity.data_case_events(submission_id uuid,revision int,actor_id uuid,state text,reason text,created_at timestamptz default now(),primary key(submission_id,revision));
create table tw_identity.audit(actor_id uuid,org_id uuid,event text,target_id uuid);
create table tw_identity.data_intake_gate(
 singleton boolean primary key,approval_output_enabled boolean,attachment_reservations_enabled boolean,
 attachment_transfers_enabled boolean,attachment_cleanup_enabled boolean,staff_output_transfers_enabled boolean,
 staff_output_cleanup_worker_enabled boolean,staff_output_pages_enabled boolean,
 approval_output_downloads_enabled boolean,attachment_downloads_enabled boolean
);
insert into tw_identity.data_intake_gate values(true,true,true,true,true,true,true,true,true,true);
create table tw_identity.attachment_destinations(id uuid primary key,org_id uuid,group_id uuid,quota_bytes bigint,enabled boolean default true);
create table tw_identity.attachment_reservations(destination_id uuid,expected_bytes bigint,released_at timestamptz);
create table tw_identity.approval_output_rule_versions(org_id uuid,group_id uuid,rule_version int,policy text,slots jsonb,destination_id uuid,primary key(group_id,rule_version));
create table tw_identity.storage_attempts_v2(applicant_reservation_id uuid,output_reservation_id uuid,object_id uuid);
create table tw_identity.multipart_upload_sessions(output_reservation_id uuid);
create table public.staff(org_id uuid,group_id uuid,actor_id uuid,role_name text);
create function tw_identity.actor() returns uuid language sql stable as $$select current_setting('fixture.actor')::uuid$$;
create function tw_identity.data_staff_role(uuid,uuid,uuid) returns text language sql stable as $$
 select role_name from public.staff where org_id=$1 and group_id=$2 and actor_id=$3
$$;
create function tw_identity.require_data_processing() returns void language plpgsql as $$begin return; end$$;
create function tw_identity.require_staff_output_runtime() returns void language plpgsql as $$begin return; end$$;
create function tw_identity.group_directory_lock(uuid,uuid) returns void language plpgsql as $$begin return; end$$;
create function tw_identity.configured_destination_accepts_new_files(uuid) returns boolean language sql as $$
 select enabled from tw_identity.attachment_destinations where id=$1
$$;
create function tw_identity.runtime_destination_registered(uuid) returns boolean language sql as $$select true$$;
create function tw_identity.require_bound_storage_cleanup(uuid,text,text) returns void language plpgsql as $$begin return; end$$;
create function tw_identity.data_submission_projection(s tw_identity.data_submissions) returns jsonb language sql stable as $$
 select jsonb_build_object('submissionId',s.id,'revision',s.revision)
$$;
