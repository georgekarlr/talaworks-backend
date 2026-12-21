-- Private D3.6 reservation command and immutable receipt marker.
-- No operational grants, publication binding writer, upload or cleanup.
begin;
alter table tw_identity.data_intake_gate add column workflow_attachment_reservations_enabled boolean not null default false;

-- A row inserted for ownership testing or future maintenance is not a
-- successful command receipt. Only a committed reservation command inserts
-- this marker in the same transaction as revision and audit changes.
create table tw_identity.workflow_attachment_reservation_receipts(
 reservation_id uuid primary key references tw_identity.workflow_attachment_reservations(id),
 created_at timestamptz not null default clock_timestamp()
);
alter table tw_identity.workflow_attachment_reservation_receipts enable row level security;
revoke all on tw_identity.workflow_attachment_reservation_receipts from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_attachment_receipt_immutable before update or delete on tw_identity.workflow_attachment_reservation_receipts
 for each row execute function tw_identity.workflow_immutable_record();

create function tw_identity.workflow_reserve_attachment(
 p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,
 p_visit_revision integer,p_step_revision integer,p_unit_revision integer,
 p_field uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;
 s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;
 w tw_identity.workflow_versions%rowtype;d tw_identity.attachment_destinations%rowtype;
 r tw_identity.workflow_attachment_reservations%rowtype;fp text;c jsonb;visibility jsonb;replay boolean;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_attachment_ownership_enabled and workflow_attachment_reservations_enabled for share;
 if not found then raise exception 'Workflow reservation unavailable' using errcode='42501';end if;
 if p_field is null or p_key is null or p_bytes is null or p_bytes not between 1 and 10485760
 or p_mime is null or p_mime not in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain')
 or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$'
 or p_visit_revision is null or p_visit_revision<1 or p_step_revision is null or p_step_revision<1 or p_unit_revision is null or p_unit_revision<1
 then raise exception 'Invalid workflow reservation' using errcode='22023';end if;
 -- Existing canonical context locks organization/group/application/visit,
 -- checks exact applicant eligibility and rechecks deletion freeze.
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'applicant');
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit for update;
 if not found or u.state not in ('awaiting_submission','draft') or (u.kind='primary' and s.state<>'awaiting_submission') or (u.kind='additional' and s.state<>'in_review')
 then raise exception 'Submission unavailable' using errcode='42501';end if;
 select * into w from tw_identity.workflow_versions where (org_id,group_id,version)=(v.org_id,v.group_id,v.version) and sealed_at is not null;
 if not found or w.attachment_destination_id is null then raise exception 'Workflow attachment destination unavailable' using errcode='42501';end if;
 -- Shared lock with legacy applicant/output reservation accounting.
 select * into d from tw_identity.attachment_destinations where (org_id,group_id,id)=(v.org_id,v.group_id,w.attachment_destination_id) for update;
 if not found or not tw_identity.runtime_destination_registered(d.id) then raise exception 'Workflow attachment binding unavailable' using errcode='42501';end if;
 if d.mode='talaworks_managed' then select fingerprint into fp from tw_identity.managed_destination_bindings where destination_id=d.id;
 elsif d.mode='byos' then select fingerprint into fp from tw_identity.byos_destination_bindings where destination_id=d.id;
 else raise exception 'Workflow attachment binding unavailable' using errcode='42501';end if;
 if fp is null or not coalesce(tw_identity.physical_binding_matches(d.id,d.mode,fp),false) then raise exception 'Workflow attachment binding unavailable' using errcode='42501';end if;
 -- Lookup before new-request revision/count/quota checks. Exact retry may
 -- legitimately refer to the previous revision and an already full field.
 select * into r from tw_identity.workflow_attachment_reservations where submission_id=u.id and request_key=p_key;
 replay:=found;
 if replay then
  if (r.org_id,r.group_id,r.version,r.application_id,r.applicant_id,r.visit_id,r.step_id,r.step_instance_id,r.form_id,r.destination_id,r.binding_mode,r.binding_fingerprint,r.field_id,r.expected_bytes,r.expected_mime,r.expected_sha256,r.visit_revision,r.step_revision,r.submission_revision)
   is distinct from (v.org_id,v.group_id,v.version,v.application_id,a,v.id,s.step_id,s.id,u.form_id,d.id,d.mode,fp,p_field,p_bytes,p_mime,p_sha256,p_visit_revision,p_step_revision,p_unit_revision)
   or not exists(select 1 from tw_identity.workflow_attachment_reservation_receipts where reservation_id=r.id)
   or exists(select 1 from tw_identity.workflow_file_retirements where reservation_id=r.id)
   or r.expires_at<=clock_timestamp()
  then raise exception 'Workflow reservation key conflict or expired' using errcode='40001';end if;
  if (v.revision::bigint,s.revision,u.revision::bigint) is distinct from (r.visit_revision::bigint+1,r.step_revision,r.submission_revision::bigint+1)
  then raise exception 'Workflow reservation revision conflict' using errcode='40001';end if;
  c:=tw_identity.workflow_unit_condition_context(u);
  if c is not null then
   visibility:=tw_identity.workflow_unit_visibility(u,u.answers,false);
   if not coalesce((visibility->'visibleFieldIds') ? r.field_id::text,false) then raise exception 'Workflow attachment field hidden' using errcode='42501';end if;
  end if;
 else
  if (v.revision,s.revision,u.revision) is distinct from (p_visit_revision,p_step_revision,p_unit_revision)
   or greatest(v.revision,u.revision)>=2147483647
  then raise exception 'Workflow reservation revision conflict' using errcode='40001';end if;
  -- Existing row guard independently checks exact sealed field/visibility,
  -- physical binding, count, quota and ownership. All rows stay charged.
  insert into tw_identity.workflow_attachment_reservations(
   org_id,group_id,version,application_id,applicant_id,visit_id,step_id,step_instance_id,form_id,submission_id,
   field_id,request_key,destination_id,binding_mode,binding_fingerprint,visit_revision,step_revision,submission_revision,expected_bytes,expected_mime,expected_sha256)
  values(v.org_id,v.group_id,v.version,v.application_id,a,v.id,s.step_id,s.id,u.form_id,u.id,
   p_field,p_key,d.id,d.mode,fp,v.revision,s.revision,u.revision,p_bytes,p_mime,p_sha256) returning * into r;
  -- Reservation changes the editable unit and visit, not step progression.
  -- Match existing draft-save revision semantics; no new official chat event.
  update tw_identity.workflow_submission_units set revision=revision+1 where id=u.id returning * into u;
  update tw_identity.workflow_visits set revision=revision+1 where id=v.id returning * into v;
  insert into tw_identity.workflow_attachment_reservation_receipts(reservation_id) values(r.id);
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,v.org_id,'workflow_attachment_reserved',r.id);
 end if;
 -- Stable, minimal receipt. No provider details, hash, filename, object ID
 -- or upload authorization. Never report a new success on stale replay.
 return jsonb_build_object('reservationId',r.id,'submissionId',u.id,'fieldId',r.field_id,
  'visitRevision',v.revision,'stepRevision',s.revision,'submissionRevision',u.revision,
  'bytes',r.expected_bytes,'mime',r.expected_mime,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,'state','reserved');
end $$;
revoke all on function tw_identity.workflow_reserve_attachment(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,integer,uuid,uuid,bigint,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
