-- Private workflow storage integration. Only a trusted verifier can attest
-- an exact stored generation after reading its bytes. No runtime grants.
begin;
create table tw_identity.workflow_upload_claims(
 reservation_id uuid primary key references tw_identity.workflow_attachment_reservations(id),
 attempt_id uuid not null unique default gen_random_uuid(),
 unique(reservation_id,attempt_id)
);
create table tw_identity.workflow_stored_files(
 reservation_id uuid primary key,
 attempt_id uuid not null,
 generation text not null check(length(generation)<=512 and generation ~ '^[A-Za-z0-9._-]+$'),
 foreign key(reservation_id,attempt_id) references tw_identity.workflow_upload_claims(reservation_id,attempt_id),
 unique(reservation_id,attempt_id,generation)
);
alter table tw_identity.workflow_upload_claims enable row level security;
alter table tw_identity.workflow_stored_files enable row level security;
revoke all on tw_identity.workflow_upload_claims,tw_identity.workflow_stored_files from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_upload_claim_immutable before update or delete on tw_identity.workflow_upload_claims
 for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_stored_file_immutable before update or delete on tw_identity.workflow_stored_files
 for each row execute function tw_identity.workflow_immutable_record();

create table tw_identity.workflow_verified_files(
 reservation_id uuid primary key references tw_identity.workflow_attachment_reservations(id),
 attachment_id uuid not null unique default gen_random_uuid(),
 attempt_id uuid not null unique,
 generation text not null check(length(generation)<=512 and generation ~ '^[A-Za-z0-9._-]+$'),
 foreign key(reservation_id,attempt_id,generation) references tw_identity.workflow_stored_files(reservation_id,attempt_id,generation),
 verified_at timestamptz not null default clock_timestamp()
);
alter table tw_identity.workflow_verified_files enable row level security;
revoke all on tw_identity.workflow_verified_files from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_verified_file_immutable before update or delete on tw_identity.workflow_verified_files
 for each row execute function tw_identity.workflow_immutable_record();

create function tw_identity.workflow_files_enabled() returns boolean
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_verified_files_enabled
  and workflow_attachment_ownership_enabled and workflow_attachment_reservations_enabled for share;
 return found;
end $$;

-- Repeat mutable authorization before a claim, status read or commit.
create function tw_identity.workflow_check_upload(r tw_identity.workflow_attachment_reservations) returns void
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;
 u tw_identity.workflow_submission_units%rowtype;visible jsonb;
begin
 if not tw_identity.workflow_files_enabled() or r.applicant_id is distinct from tw_identity.actor()
  or not exists(select 1 from tw_identity.workflow_attachment_reservation_receipts where reservation_id=r.id)
 then raise exception 'Upload unavailable' using errcode='42501';end if;
 v:=tw_identity.workflow_visit_context(r.org_id,r.group_id,r.application_id,r.visit_id,'applicant');
 select * into strict s from tw_identity.workflow_step_instances where visit_id=v.id and id=r.step_instance_id for update;
 select * into strict u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=r.submission_id for update;
  if exists(select 1 from tw_identity.workflow_file_retirements where reservation_id=r.id) then raise exception 'Upload retired' using errcode='42501';end if;
  if (v.revision,s.revision,u.revision) is distinct from (r.visit_revision+1,r.step_revision,r.submission_revision+1)
   or greatest(v.revision,u.revision)>=2147483647 then raise exception 'Stale verification' using errcode='40001';end if;
  if u.state not in ('awaiting_submission','draft') or (u.kind='primary' and s.state<>'awaiting_submission')
   or (u.kind='additional' and s.state<>'in_review') then raise exception 'File is no longer editable' using errcode='42501';end if;
  visible:=tw_identity.workflow_unit_visibility(u,u.answers,false);
  if (visible->'visibleFieldIds' ? r.field_id::text) is distinct from true then raise exception 'Field hidden' using errcode='42501';end if;
  perform 1 from tw_identity.attachment_destinations where id=r.destination_id and org_id=r.org_id and group_id=r.group_id for update;
  if not found or not tw_identity.runtime_destination_registered(r.destination_id)
   or tw_identity.physical_binding_matches(r.destination_id,r.binding_mode,r.binding_fingerprint) is distinct from true
   or r.expires_at<=clock_timestamp() then raise exception 'Verification unavailable' using errcode='42501';end if;
end $$;

create function tw_identity.workflow_claim_upload(p_reservation uuid) returns uuid
language plpgsql security definer set search_path='' as $$
declare r tw_identity.workflow_attachment_reservations%rowtype;attempt uuid;
begin
 select * into strict r from tw_identity.workflow_attachment_reservations where id=p_reservation;
 perform tw_identity.workflow_check_upload(r);
 insert into tw_identity.workflow_upload_claims(reservation_id) values(r.id) returning attempt_id into attempt;
 return attempt;
end $$;

-- Preserve a known provider generation even when eligibility changed after
-- the write. This marker cannot authorize reading, submitting or committing.
create function tw_identity.workflow_mark_stored(p_reservation uuid,p_attempt uuid,p_object uuid,p_generation text) returns void
language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from tw_identity.workflow_attachment_reservations where id=p_reservation and object_id=p_object)
 then raise exception 'Unexpected stored object' using errcode='42501';end if;
 insert into tw_identity.workflow_stored_files(reservation_id,attempt_id,generation) values(p_reservation,p_attempt,p_generation);
end $$;

-- Called by the private commit repository. The browser cannot assert storage
-- identity, verified content, or an attachment ID. No answers are written here.
create function tw_identity.workflow_verified_receipt(p_reservation uuid,p_object uuid,p_attempt uuid,p_generation text,
 p_bytes bigint,p_mime text,p_sha256 text,p_destination uuid,p_fingerprint text,p_lookup boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.workflow_attachment_reservations%rowtype; e tw_identity.workflow_verified_files%rowtype;
 v tw_identity.workflow_visits%rowtype;
begin
 if not tw_identity.workflow_files_enabled() then raise exception 'File commit unavailable' using errcode='42501';end if;
 select * into r from tw_identity.workflow_attachment_reservations where id=p_reservation;
 if not found or r.applicant_id is distinct from tw_identity.actor()
  or (r.object_id,r.expected_bytes,r.expected_mime,r.expected_sha256,r.destination_id,r.binding_fingerprint)
    is distinct from (p_object,p_bytes,p_mime,p_sha256,p_destination,p_fingerprint)
  or p_attempt is null or p_generation is null or length(p_generation)>512 or p_generation !~ '^[A-Za-z0-9._-]+$'
  or not exists(select 1 from tw_identity.workflow_attachment_reservation_receipts where reservation_id=r.id)
 then raise exception 'Verification does not match reservation' using errcode='42501';end if;
 v:=tw_identity.workflow_visit_context(r.org_id,r.group_id,r.application_id,r.visit_id,'applicant');
 if exists(select 1 from tw_identity.workflow_file_retirements where reservation_id=r.id) then raise exception 'Upload retired' using errcode='42501';end if;
 select * into e from tw_identity.workflow_verified_files where reservation_id=r.id;
 if found then
  if (e.attempt_id,e.generation) is distinct from (p_attempt,p_generation) then raise exception 'Verification conflict' using errcode='40001';end if;
 else
  if p_lookup is distinct from false then return null;end if;
  perform tw_identity.workflow_check_upload(r);
  insert into tw_identity.workflow_verified_files(reservation_id,attempt_id,generation)
   values(r.id,p_attempt,p_generation) returning * into e;
  update tw_identity.workflow_submission_units set revision=revision+1 where id=r.submission_id;
  update tw_identity.workflow_visits set revision=revision+1 where id=v.id;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(r.applicant_id,r.org_id,'workflow_file_verified',e.attachment_id);
 end if;
 return jsonb_build_object('attachmentId',e.attachment_id,'reservationId',r.id,'submissionId',r.submission_id,'fieldId',r.field_id,
  'visitRevision',r.visit_revision+2,'stepRevision',r.step_revision,'submissionRevision',r.submission_revision+2,
  'bytes',r.expected_bytes,'mime',r.expected_mime,'state','committed');
end $$;

create function tw_identity.workflow_commit_verified_file(p_reservation uuid,p_object uuid,p_attempt uuid,p_generation text,
 p_bytes bigint,p_mime text,p_sha256 text,p_destination uuid,p_fingerprint text) returns jsonb
language sql security definer set search_path='' as $$
 select tw_identity.workflow_verified_receipt($1,$2,$3,$4,$5,$6,$7,$8,$9,false);
$$;

-- A second reservation or save must not invalidate a pending upload.
-- During reservation creation the receipt is inserted after the revision
-- update, while a commit records its evidence before updating the unit.
create function tw_identity.workflow_protect_uploads() returns trigger
language plpgsql security definer set search_path='' as $$
declare visibility jsonb;
begin
 if old.state not in ('awaiting_submission','draft') or new.state not in ('awaiting_submission','draft') then return new;end if;
 if exists(select 1 from tw_identity.workflow_active_reservations r
  join tw_identity.workflow_attachment_reservation_receipts q on q.reservation_id=r.id
  left join tw_identity.workflow_verified_files e on e.reservation_id=r.id
  where r.submission_id=old.id and e.reservation_id is null)
 then raise exception 'Upload in progress' using errcode='42501';end if;
 if new.answers is distinct from old.answers then
  visibility:=tw_identity.workflow_unit_visibility(old,new.answers,false);
  if exists(select 1 from tw_identity.workflow_active_reservations r
   where r.submission_id=old.id and (visibility->'visibleFieldIds' ? r.field_id::text) is distinct from true)
  then raise exception 'This change hides an attachment' using errcode='42501';end if;
 end if;
 return new;
end $$;
create trigger workflow_protect_uploads before update on tw_identity.workflow_submission_units
 for each row execute function tw_identity.workflow_protect_uploads();
revoke all on function tw_identity.workflow_protect_uploads() from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

-- Reservations and their commits are immutable. A submitted unit cannot
-- acquire more files. Pending, expired or hidden reservations never count.
create function tw_identity.workflow_check_files(u tw_identity.workflow_submission_units,p jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare dst uuid; f jsonb; n integer; any_file boolean:=false;
begin
 select attachment_destination_id into dst from tw_identity.workflow_versions
  where org_id=u.org_id and group_id=u.group_id and version=u.version and sealed_at is not null;
 if dst is null then raise exception 'Missing file destination' using errcode='42501';end if;
 if u.state not in ('submitted','accepted') then
  if not tw_identity.workflow_files_enabled() then raise exception 'File submission unavailable' using errcode='42501';end if;
  perform 1 from tw_identity.attachment_destinations where id=dst and org_id=u.org_id and group_id=u.group_id for update;
  if not found or not tw_identity.runtime_destination_registered(dst) then raise exception 'Storage unavailable' using errcode='42501';end if;
 end if;
 if exists(select 1 from tw_identity.workflow_active_reservations r
  left join tw_identity.workflow_verified_files e on e.reservation_id=r.id
  where r.submission_id=u.id and (e.reservation_id is null or r.destination_id<>dst
    or (p->'visibleFieldIds' ? r.field_id::text) is distinct from true
    or (u.state not in ('submitted','accepted') and tw_identity.physical_binding_matches(dst,r.binding_mode,r.binding_fingerprint) is distinct from true)))
 then raise exception 'Pending, hidden or unavailable attachment' using errcode='42501';end if;
 for f in select value from jsonb_array_elements(p#>'{form,fields}') where value->>'type'='attachment' loop
  select count(*) into n from tw_identity.workflow_active_reservations r
   join tw_identity.workflow_verified_files e on e.reservation_id=r.id where r.submission_id=u.id and r.field_id=(f->>'id')::uuid;
  if n<(f->>'minFiles')::bigint or n>(f->>'maxFiles')::bigint then raise exception 'File count outside policy' using errcode='22023';end if;
  any_file:=any_file or n>0;
 end loop;
 return any_file;
end $$;

create or replace function tw_identity.workflow_unit_visibility(u tw_identity.workflow_submission_units,p_answers jsonb,p_complete boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c jsonb;p jsonb;
begin
 c:=tw_identity.workflow_unit_condition_context(u);
 if c is null then return null;end if;
 if p_complete and exists(select 1 from jsonb_array_elements(c#>'{form,fields}') where value->>'type'='attachment') then
  p:=tw_identity.workflow_condition_projection(c->'form',c->'conditions',c->'routeIds',p_answers);
  if p->'answers' is distinct from p_answers then raise exception 'Hidden answers must be cleared' using errcode='22023';end if;
  perform tw_identity.workflow_validate_answer_values(p->'form',p_answers,true,tw_identity.workflow_check_files(u,p));
 else
  p:=tw_identity.workflow_validate_conditional_answers(c->'form',c->'conditions',c->'routeIds',p_answers,p_complete);
 end if;
 return jsonb_build_object('visibleFieldIds',p->'visibleFieldIds','hiddenFieldIds',p->'hiddenFieldIds');
end $$;
revoke all on function tw_identity.workflow_check_upload(tw_identity.workflow_attachment_reservations),
 tw_identity.workflow_claim_upload(uuid),tw_identity.workflow_mark_stored(uuid,uuid,uuid,text),
 tw_identity.workflow_files_enabled(),tw_identity.workflow_check_files(tw_identity.workflow_submission_units,jsonb),
 tw_identity.workflow_verified_receipt(uuid,uuid,uuid,text,bigint,text,text,uuid,text,boolean),
 tw_identity.workflow_commit_verified_file(uuid,uuid,uuid,text,bigint,text,text,uuid,text)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Use the existing authorized unit projection for both current and historical
-- reads. Draft visibility is intentionally unavailable to staff. The page
-- contains neither storage identifiers nor credentials or original names.
alter table tw_identity.data_intake_gate add column workflow_file_downloads_enabled boolean not null default false;
create function tw_identity.workflow_require_file_access(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,
 p_field uuid,p_revision integer,p_access text,p_history boolean) returns void
language plpgsql security definer set search_path='' as $$
declare detail jsonb;
begin
 if p_access is null or p_access not in ('staff','applicant') or p_history is null or p_field is null or p_revision is null
 then raise exception 'Invalid file request' using errcode='22023';end if;
 if not tw_identity.workflow_files_enabled() then raise exception 'File access unavailable' using errcode='42501';end if;
 detail:=case when p_history then tw_identity.workflow_history_unit_detail(p_org,p_group,p_application,p_visit,p_step,p_unit,p_access)
  else tw_identity.workflow_unit_detail(p_org,p_group,p_application,p_visit,p_step,p_unit,p_access) end;
 if (detail#>>'{progress,submissionRevision}')::integer is distinct from p_revision
  or (detail#>'{conditional,fieldVisibility,visibleFieldIds}' ? p_field::text) is distinct from true
  or not exists(select 1 from jsonb_array_elements(detail#>'{form,fields}') f where f.value->>'id'=p_field::text and f.value->>'type'='attachment')
 then raise exception 'File access unavailable' using errcode='42501';end if;
end $$;

-- Internal resolver only. Run in a fresh, short transaction on each side
-- of the provider read. Do not pass its result through a public endpoint.
create function tw_identity.workflow_download_target(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,
 p_field uuid,p_revision integer,p_access text,p_history boolean,p_attachment uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r record;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_file_downloads_enabled for share;
 if not found then raise exception 'Download unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_file_access(p_org,p_group,p_application,p_visit,p_step,p_unit,p_field,p_revision,p_access,p_history);
 select x.*,e.generation into r from tw_identity.workflow_active_reservations x
  join tw_identity.workflow_verified_files e on e.reservation_id=x.id
  where e.attachment_id=p_attachment and (x.org_id,x.group_id,x.application_id,x.visit_id,x.step_instance_id,x.submission_id,x.field_id)
   =(p_org,p_group,p_application,p_visit,p_step,p_unit,p_field);
 if not found then raise exception 'Download unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id and org_id=p_org and group_id=p_group for share;
 if not found or tw_identity.runtime_destination_registered(r.destination_id) is distinct from true
  or tw_identity.physical_binding_matches(r.destination_id,r.binding_mode,r.binding_fingerprint) is distinct from true
 then raise exception 'Download unavailable' using errcode='42501';end if;
 return jsonb_build_object('actorId',tw_identity.actor(),'organizationId',r.org_id,'groupId',r.group_id,'applicationId',r.application_id,
  'visitId',r.visit_id,'stepInstanceId',r.step_instance_id,'submissionId',r.submission_id,'fieldId',r.field_id,
  'submissionRevision',p_revision,'access',p_access,'history',p_history,'attachmentId',p_attachment,
  'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,'objectId',r.object_id,
  'generation',r.generation,'bytes',r.expected_bytes,'sha256',r.expected_sha256,'mime',r.expected_mime);
end $$;
revoke all on function tw_identity.workflow_require_file_access(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,text,boolean),
 tw_identity.workflow_download_target(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,text,boolean,uuid)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

create function tw_identity.workflow_file_page(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,
 p_field uuid,p_revision integer,p_access text,p_history boolean,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare items jsonb;cursor_id uuid;
begin
 if p_limit is null or p_limit not between 1 and 50 then raise exception 'Invalid page request' using errcode='22023';end if;
 perform tw_identity.workflow_require_file_access(p_org,p_group,p_application,p_visit,p_step,p_unit,p_field,p_revision,p_access,p_history);
 with page as (
  select e.attachment_id,r.expected_bytes,r.expected_mime,row_number() over(order by e.attachment_id) n
  from tw_identity.workflow_active_reservations r join tw_identity.workflow_verified_files e on e.reservation_id=r.id
  where (r.org_id,r.group_id,r.application_id,r.visit_id,r.step_instance_id,r.submission_id,r.field_id)
   =(p_org,p_group,p_application,p_visit,p_step,p_unit,p_field) and (p_after is null or e.attachment_id>p_after)
  order by e.attachment_id limit p_limit+1
 )
 select coalesce(jsonb_agg(jsonb_build_object('attachmentId',attachment_id,'fieldId',p_field,'state','committed',
  'bytes',expected_bytes,'mime',expected_mime) order by attachment_id) filter(where n<=p_limit),'[]'::jsonb),
  case when count(*)>p_limit then (array_agg(attachment_id order by attachment_id))[p_limit] end
 into items,cursor_id from page;
 return jsonb_build_object('submissionId',p_unit,'submissionRevision',p_revision,'fieldId',p_field,'items',items,'nextAfter',cursor_id);
end $$;
revoke all on function tw_identity.workflow_file_page(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,text,boolean,uuid,integer)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
