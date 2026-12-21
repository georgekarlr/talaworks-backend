-- D3.6 private ownership/accounting foundation. No operational reservation
-- command, publication overload, storage transfer, release, or new grants.
-- Every reservation remains charged until its own release receipt exists.
begin;
alter table tw_identity.data_intake_gate add column workflow_attachment_ownership_enabled boolean not null default false;

-- A destination must be selected at publication, before sealing. The existing
-- version immutability guard prevents retroactively binding a sealed version.
-- The publication overload supplies the destination before sealing.
alter table tw_identity.workflow_versions
 add constraint workflow_attachment_version_destination_fk foreign key(org_id,group_id,attachment_destination_id)
  references tw_identity.attachment_destinations(org_id,group_id,id),
 add constraint workflow_attachment_version_destination_key unique(org_id,group_id,version,attachment_destination_id);

alter table tw_identity.workflow_applications add constraint workflow_attachment_application_owner_key unique(org_id,id,applicant_id);
alter table tw_identity.workflow_visits add constraint workflow_attachment_visit_owner_key unique(org_id,group_id,version,id,application_id);
alter table tw_identity.workflow_submission_units add constraint workflow_attachment_unit_owner_key unique(org_id,group_id,version,visit_id,step_id,step_instance_id,form_id,id);

create table tw_identity.workflow_attachment_reservations(
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null,group_id uuid not null,version integer not null,
 application_id uuid not null,applicant_id uuid not null,visit_id uuid not null,
 step_id uuid not null,step_instance_id uuid not null,form_id uuid not null,submission_id uuid not null,
 field_id uuid not null,request_key uuid not null,
 destination_id uuid not null,binding_mode text not null check(binding_mode in ('talaworks_managed','byos')),
 binding_fingerprint text not null check(binding_fingerprint ~ '^[a-f0-9]{64}$'),
 object_id uuid not null unique default gen_random_uuid(),
 visit_revision integer not null check(visit_revision>0),
 step_revision integer not null check(step_revision>0),
 submission_revision integer not null check(submission_revision>0),
 expected_bytes bigint not null check(expected_bytes between 1 and 10485760),
 expected_mime text not null check(expected_mime in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain')),
 expected_sha256 text not null check(expected_sha256 ~ '^[a-f0-9]{64}$'),
 created_at timestamptz not null default clock_timestamp(),
 expires_at timestamptz not null default (clock_timestamp()+interval '5 minutes'),
 unique(submission_id,request_key),
 foreign key(org_id,application_id,applicant_id) references tw_identity.workflow_applications(org_id,id,applicant_id),
 foreign key(org_id,group_id,version,visit_id,application_id) references tw_identity.workflow_visits(org_id,group_id,version,id,application_id),
 foreign key(org_id,group_id,version,visit_id,step_id,step_instance_id,form_id,submission_id)
  references tw_identity.workflow_submission_units(org_id,group_id,version,visit_id,step_id,step_instance_id,form_id,id),
 foreign key(org_id,group_id,version,destination_id) references tw_identity.workflow_versions(org_id,group_id,version,attachment_destination_id),
 check(expires_at>created_at)
);
create index workflow_attachment_destination_charge on tw_identity.workflow_attachment_reservations(destination_id);
create index workflow_attachment_unit_fields on tw_identity.workflow_attachment_reservations(submission_id,field_id);
alter table tw_identity.workflow_attachment_reservations enable row level security;
revoke all on tw_identity.workflow_attachment_reservations from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

-- A file slot and a storage charge have separate lifetimes. Keep the
-- original allocation and object identity immutable, even after release.
create table tw_identity.workflow_file_retirements(
 reservation_id uuid primary key references tw_identity.workflow_attachment_reservations(id),
 cleanup_key uuid not null unique default gen_random_uuid(),
 kind text not null check(kind in ('cancelled','detached','abandoned')),
 visit_revision integer not null,step_revision integer not null,submission_revision integer not null,
 retired_at timestamptz not null default clock_timestamp()
);
create table tw_identity.workflow_file_releases(
 reservation_id uuid primary key references tw_identity.workflow_file_retirements(reservation_id),
 reason text not null check(reason in ('never_claimed','verified_absent')),
 visit_revision integer not null,step_revision integer not null,submission_revision integer not null,
 released_at timestamptz not null default clock_timestamp()
);
alter table tw_identity.workflow_file_retirements enable row level security;
alter table tw_identity.workflow_file_releases enable row level security;
create trigger workflow_retirement_immutable before update or delete on tw_identity.workflow_file_retirements
 for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_release_immutable before update or delete on tw_identity.workflow_file_releases
 for each row execute function tw_identity.workflow_immutable_record();
create view tw_identity.workflow_active_reservations with (security_invoker=true) as
 select r.* from tw_identity.workflow_attachment_reservations r
 where not exists(select 1 from tw_identity.workflow_file_retirements t where t.reservation_id=r.id);
revoke all on tw_identity.workflow_file_retirements,tw_identity.workflow_file_releases,tw_identity.workflow_active_reservations
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

-- One authoritative accounting boundary. No parallel D3 quota column,
-- no double booking into a synthetic D1 submission, no release on expiry.
create or replace function tw_identity.destination_charged_bytes(p_destination uuid) returns numeric
language sql stable security definer set search_path='' as $$
 select coalesce((select sum(expected_bytes) from tw_identity.attachment_reservations where destination_id=p_destination and released_at is null),0)
 + coalesce((select sum(expected_bytes) from tw_identity.approval_output_reservations where destination_id=p_destination and released_at is null),0)
 + coalesce((select sum(expected_bytes) from tw_identity.workflow_attachment_reservations r where r.destination_id=p_destination
  and not exists(select 1 from tw_identity.workflow_file_releases l where l.reservation_id=r.id)),0)
$$;

-- Owner-private row guard; not a reservation RPC or replay protocol.
-- All future writers must take the same parent/destination locks before
-- inserting and atomically update revisions/receipts. The guard is additional
-- defense, not a replacement for that command. No updates/deletes at all yet.
create function tw_identity.workflow_attachment_ownership_guard() returns trigger
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;
 u tw_identity.workflow_submission_units%rowtype;w tw_identity.workflow_versions%rowtype;
 d tw_identity.attachment_destinations%rowtype;f jsonb;c jsonb;visibility jsonb;n bigint;
begin
 if tg_op<>'INSERT' then raise exception 'Workflow reservation immutable' using errcode='42501';end if;
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_attachment_ownership_enabled for share;
 if not found then raise exception 'Workflow attachment ownership unavailable' using errcode='42501';end if;
 v:=tw_identity.workflow_visit_context(new.org_id,new.group_id,new.application_id,new.visit_id,'applicant');
 if v.version is distinct from new.version or tw_identity.actor() is distinct from new.applicant_id then raise exception 'Workflow attachment scope mismatch' using errcode='42501';end if;
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=new.step_instance_id and step_id=new.step_id for update;
 if not found then raise exception 'Workflow attachment step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=new.submission_id and form_id=new.form_id for update;
 if not found or u.state not in ('awaiting_submission','draft') or (u.kind='primary' and s.state<>'awaiting_submission') or (u.kind='additional' and s.state<>'in_review')
 then raise exception 'Workflow attachment unit unavailable' using errcode='42501';end if;
 if (v.revision,s.revision,u.revision) is distinct from (new.visit_revision,new.step_revision,new.submission_revision)
 then raise exception 'Workflow attachment revision conflict' using errcode='40001';end if;
 select * into w from tw_identity.workflow_versions where (org_id,group_id,version)=(v.org_id,v.group_id,v.version) and sealed_at is not null;
 if not found or w.attachment_destination_id is distinct from new.destination_id then raise exception 'Workflow attachment destination unavailable' using errcode='42501';end if;
 select e.value into f from tw_identity.workflow_forms t cross join lateral jsonb_array_elements(t.definition->'fields') e
 where (t.org_id,t.group_id,t.version,t.step_id,t.id,t.purpose)=(u.org_id,u.group_id,u.version,u.step_id,u.form_id,u.kind) and e.value->>'id'=new.field_id::text;
 if not found or f->>'type' is distinct from 'attachment' or not coalesce(f->'allowedMimeTypes' ? new.expected_mime,false)
 or (f->>'maxBytes' is not null and new.expected_bytes>(f->>'maxBytes')::bigint)
 then raise exception 'Workflow attachment field policy mismatch' using errcode='22023';end if;
 c:=tw_identity.workflow_unit_condition_context(u);
 if c is not null then
  visibility:=tw_identity.workflow_unit_visibility(u,u.answers,false);
  if not coalesce((visibility->'visibleFieldIds') ? new.field_id::text,false) then raise exception 'Workflow attachment field hidden' using errcode='42501';end if;
 end if;
 select * into d from tw_identity.attachment_destinations where (org_id,group_id,id)=(v.org_id,v.group_id,new.destination_id) for update;
 if not found or not tw_identity.runtime_destination_registered(new.destination_id)
 or not tw_identity.physical_binding_matches(new.destination_id,new.binding_mode,new.binding_fingerprint)
 then raise exception 'Workflow attachment binding unavailable' using errcode='42501';end if;
 if new.expires_at<=clock_timestamp() or new.expires_at>clock_timestamp()+interval '5 minutes' or new.created_at>clock_timestamp()
 then raise exception 'Workflow attachment expiry invalid' using errcode='22023';end if;
 -- Only active rows occupy field slots. Expiry alone never releases capacity.
 select count(*) into n from tw_identity.workflow_active_reservations where submission_id=u.id and field_id=new.field_id;
 if (f->>'maxFiles' is not null and n>=(f->>'maxFiles')::bigint)
 or tw_identity.destination_charged_bytes(d.id)+new.expected_bytes>d.quota_bytes
 then raise exception 'Workflow attachment capacity exceeded' using errcode='40001';end if;
 if exists(select 1 from tw_identity.attachment_reservations where object_id=new.object_id)
 or exists(select 1 from tw_identity.approval_output_reservations where object_id=new.object_id)
 then raise exception 'Workflow attachment object conflict' using errcode='40001';end if;
 return new;
end $$;
create trigger workflow_attachment_ownership_guard before insert or update or delete on tw_identity.workflow_attachment_reservations
 for each row execute function tw_identity.workflow_attachment_ownership_guard();

-- Bound versions are also review-only. Existing advanced admission barriers
-- remain categorical; no publication flag enables a visit or transfer.
create or replace function tw_identity.workflow_guard_advanced_admission() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from tw_identity.workflow_versions w where w.org_id=new.org_id and w.group_id=new.group_id and w.version=new.version and (w.advanced_conditions is not null or w.attachment_destination_id is not null))
 then raise exception 'Advanced workflow admission unavailable' using errcode='42501';end if;
 return new;
end $$;

create or replace function tw_identity.workflow_guard_visit_version() returns trigger language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;
begin
 select * into w from tw_identity.workflow_versions where org_id=new.org_id and group_id=new.group_id and version=new.version and sealed_at is not null;
 if not found then raise exception 'Unsealed workflow version' using errcode='42501';end if;
 if w.advanced_conditions is not null or w.attachment_destination_id is not null then raise exception 'Advanced workflow admission unavailable' using errcode='42501';end if;
 if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 return new;
end $$;

revoke all on function tw_identity.destination_charged_bytes(uuid),tw_identity.workflow_attachment_ownership_guard(),
 tw_identity.workflow_guard_advanced_admission(),tw_identity.workflow_guard_visit_version()
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
