-- Private only. This migration enables no service role and grants no upload,
-- deletion or provider access. The worker must verify absence independently.
begin;
alter table tw_identity.data_intake_gate add column workflow_upload_recovery_enabled boolean not null default false;
create table tw_identity.workflow_file_absences(
 reservation_id uuid not null references tw_identity.workflow_file_retirements(reservation_id),
 visit_revision integer not null,step_revision integer not null,submission_revision integer not null,
 target jsonb not null check(jsonb_typeof(target)='object'),
 verified_at timestamptz not null default clock_timestamp(),
 primary key(reservation_id,visit_revision,step_revision,submission_revision)
);
alter table tw_identity.workflow_file_absences enable row level security;
revoke all on tw_identity.workflow_file_absences from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create trigger workflow_absence_immutable before update or delete on tw_identity.workflow_file_absences
 for each row execute function tw_identity.workflow_immutable_record();

-- Lock order matches workflow_save_submission and workflow_reserve_attachment.
-- A cancellation can still be requested after the upload expires.
create function tw_identity.workflow_recovery_scope(p_org uuid,p_group uuid,p_app uuid,p_visit uuid,p_step uuid,p_unit uuid,p_field uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;
 u tw_identity.workflow_submission_units%rowtype;dst uuid;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_upload_recovery_enabled for share;
 if not found or not tw_identity.workflow_files_enabled() then raise exception 'Recovery unavailable' using errcode='42501';end if;
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_app,p_visit,'applicant');
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit for update;
 if not found or u.state not in ('draft','awaiting_submission')
  or (u.kind='primary' and s.state<>'awaiting_submission') or (u.kind='additional' and s.state<>'in_review')
 then raise exception 'Draft unavailable' using errcode='42501';end if;
 select w.attachment_destination_id into dst from tw_identity.workflow_versions w
  join tw_identity.workflow_forms f using(org_id,group_id,version)
  where w.org_id=p_org and w.group_id=p_group and w.version=v.version and w.sealed_at is not null
   and f.step_id=s.step_id and f.id=u.form_id and f.purpose=u.kind
   and exists(select 1 from jsonb_array_elements(f.definition->'fields') x where x.value->>'id'=p_field::text and x.value->>'type'='attachment');
 if dst is null then raise exception 'Field unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=dst and org_id=p_org and group_id=p_group for update;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'applicationId',p_app,'visitId',v.id,
  'applicantId',tw_identity.actor(),'workflowVersion',v.version,'stepInstanceId',s.id,'templateId',u.form_id,
  'submissionId',u.id,'visitRevision',v.revision,'stepRevision',s.revision,'submissionRevision',u.revision);
end $$;

create function tw_identity.workflow_recovery_page(p_org uuid,p_group uuid,p_app uuid,p_visit uuid,p_step uuid,p_unit uuid,p_field uuid,
 p_vr integer,p_sr integer,p_ur integer,p_after uuid,p_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare ctx jsonb;items jsonb;next_id uuid;
begin
 if p_limit is null or p_limit not between 1 and 50 then raise exception 'Invalid page' using errcode='22023';end if;
 ctx:=tw_identity.workflow_recovery_scope(p_org,p_group,p_app,p_visit,p_step,p_unit,p_field);
 if ((ctx->>'visitRevision')::int,(ctx->>'stepRevision')::int,(ctx->>'submissionRevision')::int) is distinct from (p_vr,p_sr,p_ur)
 then raise exception 'Revision conflict' using errcode='40001';end if;
 with page as (
  select r.id,r.expected_bytes,r.expected_mime,
   case when t.kind='cancelled' then 'cancelled'
        when l.reservation_id is not null then 'removed'
        when t.reservation_id is not null then 'detached'
        when e.reservation_id is not null then 'committed'
        when c.reservation_id is not null then 'unconfirmed'
        when r.expires_at<=statement_timestamp() then 'expired'
        else 'reserved' end as status
  from tw_identity.workflow_attachment_reservations r
   join tw_identity.workflow_attachment_reservation_receipts q on q.reservation_id=r.id
   left join tw_identity.workflow_upload_claims c on c.reservation_id=r.id
   left join tw_identity.workflow_verified_files e on e.reservation_id=r.id
   left join tw_identity.workflow_file_retirements t on t.reservation_id=r.id
   left join tw_identity.workflow_file_releases l on l.reservation_id=r.id
  where r.submission_id=p_unit and r.field_id=p_field and r.applicant_id=tw_identity.actor() and (p_after is null or r.id>p_after)
  order by r.id limit p_limit+1
 ), ranked as (select *,row_number() over(order by id) n from page)
 select coalesce(jsonb_agg(jsonb_build_object('reservationId',id,'fieldId',p_field,'bytes',expected_bytes,'mime',expected_mime,
  'state',status,'canCancel',status in ('reserved','expired')) order by id) filter(where n<=p_limit),'[]'::jsonb),
  case when count(*)>p_limit then (array_agg(id order by id))[p_limit] end into items,next_id from ranked;
 return jsonb_build_object('submissionId',p_unit,'submissionRevision',p_ur,'fieldId',p_field,'items',items,'nextAfter',next_id);
end $$;

-- Only release or retirement transactions advance revisions. A caller
-- holding a stale page cannot discard a replacement file.
create function tw_identity.workflow_recovery_advance(r tw_identity.workflow_attachment_reservations,p_vr int,p_ur int,p_event text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if greatest(p_vr,p_ur)>=2147483646 then raise exception 'Revision limit' using errcode='40001';end if;
 update tw_identity.workflow_submission_units set revision=revision+1 where id=r.submission_id and revision=p_ur;
 if not found then raise exception 'Revision conflict' using errcode='40001';end if;
 update tw_identity.workflow_visits set revision=revision+1 where id=r.visit_id and revision=p_vr;
 if not found then raise exception 'Revision conflict' using errcode='40001';end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(r.applicant_id,r.org_id,p_event,r.id);
end $$;

-- Cancel uses a reservation ID. Detach uses the committed attachment ID.
-- Abandon is a separate, private recovery operation for a known stored
-- generation without a commit. Never infer absence from a lost response.
create function tw_identity.workflow_retire_draft_file(p_org uuid,p_group uuid,p_app uuid,p_visit uuid,p_step uuid,p_unit uuid,p_field uuid,
 p_vr integer,p_sr integer,p_ur integer,p_item uuid,p_kind text,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare ctx jsonb;r tw_identity.workflow_attachment_reservations%rowtype;t tw_identity.workflow_file_retirements%rowtype;
 vr int;sr int;ur int;
begin
 if p_kind is null or p_kind not in ('cancelled','detached','abandoned') or p_confirm is distinct from true or p_item is null
 then raise exception 'Explicit confirmation required' using errcode='22023';end if;
 ctx:=tw_identity.workflow_recovery_scope(p_org,p_group,p_app,p_visit,p_step,p_unit,p_field);
 vr:=(ctx->>'visitRevision')::int;sr:=(ctx->>'stepRevision')::int;ur:=(ctx->>'submissionRevision')::int;
 select x.* into r from tw_identity.workflow_attachment_reservations x
  join tw_identity.workflow_attachment_reservation_receipts q on x.id=q.reservation_id
  left join tw_identity.workflow_verified_files f on f.reservation_id=x.id
  where x.submission_id=p_unit and x.field_id=p_field and x.applicant_id=tw_identity.actor()
   and (case when p_kind='detached' then f.attachment_id else x.id end)=p_item
   and (p_kind='detached' or f.attachment_id is null);
 if not found then raise exception 'Item unavailable' using errcode='42501';end if;
 select * into t from tw_identity.workflow_file_retirements where reservation_id=r.id;
 if found then
  if t.kind<>p_kind or (t.visit_revision,t.step_revision,t.submission_revision) is distinct from (p_vr,p_sr,p_ur)
   then raise exception 'Retirement conflict' using errcode='40001';end if;
 else
  if (vr,sr,ur) is distinct from (p_vr,p_sr,p_ur) then raise exception 'Revision conflict' using errcode='40001';end if;
  if p_kind='cancelled' and exists(select 1 from tw_identity.workflow_upload_claims where reservation_id=r.id)
   then raise exception 'Upload already claimed' using errcode='42501';end if;
  if p_kind='abandoned' and not exists(select 1 from tw_identity.workflow_stored_files where reservation_id=r.id)
   then raise exception 'Storage outcome unknown' using errcode='42501';end if;
  insert into tw_identity.workflow_file_retirements(reservation_id,kind,visit_revision,step_revision,submission_revision)
   values(r.id,p_kind,vr,sr,ur);
  if p_kind='cancelled' then
   insert into tw_identity.workflow_file_releases(reservation_id,reason,visit_revision,step_revision,submission_revision)
    values(r.id,'never_claimed',vr,sr,ur);
  end if;
  perform tw_identity.workflow_recovery_advance(r,vr,ur,'workflow_file_'||p_kind);
 end if;
 return jsonb_build_object(case when p_kind='detached' then 'attachmentId' else 'reservationId' end,p_item,
  'fieldId',p_field,'submissionId',p_unit,'visitRevision',p_vr+1,'stepRevision',p_sr,'submissionRevision',p_ur+1,
  'state',case when p_kind='cancelled' then 'cancelled' else 'detached-held' end);
end $$;


-- Internal worker only. A detached row alone is never proof of absence.
create function tw_identity.workflow_cleanup_target(p_reservation uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.workflow_attachment_reservations%rowtype;ctx jsonb;result jsonb;
begin
 select * into r from tw_identity.workflow_attachment_reservations where id=p_reservation and applicant_id=tw_identity.actor();
 if not found then raise exception 'Reservation unavailable' using errcode='42501';end if;
 ctx:=tw_identity.workflow_recovery_scope(r.org_id,r.group_id,r.application_id,r.visit_id,r.step_instance_id,r.submission_id,r.field_id);
 if tw_identity.runtime_destination_registered(r.destination_id) is distinct from true
  or tw_identity.physical_binding_matches(r.destination_id,r.binding_mode,r.binding_fingerprint) is distinct from true
 then raise exception 'Binding unavailable' using errcode='42501';end if;
 select jsonb_build_object('scope',ctx,'reservationId',r.id,'fieldId',r.field_id,'cleanupKey',t.cleanup_key,
  'transferAttemptId',f.attempt_id,'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,
  'objectId',r.object_id,'generation',f.generation,'state','removal_pending') into result
  from tw_identity.workflow_file_retirements t join tw_identity.workflow_stored_files f using(reservation_id)
  where t.reservation_id=r.id and t.kind in ('detached','abandoned')
   and not exists(select 1 from tw_identity.workflow_file_releases where reservation_id=r.id);
 if not found then raise exception 'Removal unavailable' using errcode='42501';end if;
 return result;
end $$;

-- Only a trusted verifier may record a positive absence check. A timeout,
-- expired reservation or unsuccessful read cannot produce a marker.
create function tw_identity.workflow_file_absence(p_target jsonb,p_lookup boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare rid uuid:=(p_target->>'reservationId')::uuid;ctx jsonb:=p_target->'scope';
begin
 if p_lookup is null or tw_identity.workflow_cleanup_target(rid) is distinct from p_target
 then raise exception 'Removal target changed' using errcode='42501';end if;
 if not p_lookup then
  insert into tw_identity.workflow_file_absences(reservation_id,visit_revision,step_revision,submission_revision,target)
   values(rid,(ctx->>'visitRevision')::int,(ctx->>'stepRevision')::int,(ctx->>'submissionRevision')::int,p_target)
   on conflict do nothing;
 end if;
 if exists(select 1 from tw_identity.workflow_file_absences where reservation_id=rid and target=p_target)
 then return jsonb_build_object('state','verified_absent','target',p_target);end if;
 if p_lookup then return null;end if;
 raise exception 'Absence conflict' using errcode='40001';
end $$;

create function tw_identity.workflow_release_file(p_target jsonb,p_lookup boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.workflow_attachment_reservations%rowtype;l tw_identity.workflow_file_releases%rowtype;
 ctx jsonb:=p_target->'scope';vr int:=(ctx->>'visitRevision')::int;sr int:=(ctx->>'stepRevision')::int;ur int:=(ctx->>'submissionRevision')::int;
begin
 select * into r from tw_identity.workflow_attachment_reservations
  where id=(p_target->>'reservationId')::uuid and applicant_id=tw_identity.actor();
 if not found or p_lookup is null then raise exception 'Reservation unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_recovery_scope(r.org_id,r.group_id,r.application_id,r.visit_id,r.step_instance_id,r.submission_id,r.field_id);
 select * into l from tw_identity.workflow_file_releases where reservation_id=r.id;
 if found then
  if l.reason<>'verified_absent' or (l.visit_revision,l.step_revision,l.submission_revision) is distinct from (vr,sr,ur)
   or not exists(select 1 from tw_identity.workflow_file_absences where reservation_id=r.id and target=p_target)
  then raise exception 'Release conflict' using errcode='40001';end if;
 else
  if p_lookup then
   if tw_identity.workflow_cleanup_target(r.id) is distinct from p_target
   then raise exception 'Removal target changed' using errcode='42501';end if;
   return null;
  end if;
  if tw_identity.workflow_file_absence(p_target,true) is null
  then raise exception 'Verified absence required' using errcode='42501';end if;
  insert into tw_identity.workflow_file_releases(reservation_id,reason,visit_revision,step_revision,submission_revision)
   values(r.id,'verified_absent',vr,sr,ur);
  perform tw_identity.workflow_recovery_advance(r,vr,ur,'workflow_file_released');
 end if;
 return jsonb_build_object('target',p_target,'receipt',jsonb_build_object('state','released','reservationId',r.id,
  'submissionId',r.submission_id,'fieldId',r.field_id,'visitRevision',vr+1,'stepRevision',sr,'submissionRevision',ur+1));
end $$;

revoke all on function tw_identity.workflow_recovery_scope(uuid,uuid,uuid,uuid,uuid,uuid,uuid),
 tw_identity.workflow_recovery_page(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,integer,uuid,integer),
 tw_identity.workflow_recovery_advance(tw_identity.workflow_attachment_reservations,integer,integer,text),
 tw_identity.workflow_retire_draft_file(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,integer,uuid,text,boolean),
 tw_identity.workflow_cleanup_target(uuid),tw_identity.workflow_file_absence(jsonb,boolean),
 tw_identity.workflow_release_file(jsonb,boolean)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
