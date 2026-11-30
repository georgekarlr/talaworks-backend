-- Disposable database candidate after D2.3. No login, credentials or live role membership.
begin;
create role tw_attachment_service nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema tw_identity to tw_attachment_service;
-- The dedicated trusted backend, never a browser, supplies verified actor claims.
-- No direct table privileges and no grants to application roles.
create function tw_identity.service_reserve_attachment(p_submission uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 r:=tw_identity.reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 if not exists(select 1 from tw_identity.attachment_destinations where id=r.destination_id and mode='talaworks_managed') then raise exception 'Managed transfer unavailable' using errcode='42501';end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 if exists(select 1 from tw_identity.attachment_transfer_attempts where reservation_id=r.id) then raise exception 'Read status before retrying' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'submissionId',r.submission_id,'slotId',r.slot_id,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,'bytes',r.expected_bytes,'mime',r.expected_mime);
end $$;
create function tw_identity.service_claim_attachment(p_submission uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 if r.submission_id is distinct from p_submission or not exists(select 1 from tw_identity.attachment_destinations where id=r.destination_id and mode='talaworks_managed') then raise exception 'Access denied' using errcode='42501';end if;
 return tw_identity.claim_attachment_transfer(p_res,p_revision);
end $$;
create function tw_identity.my_attachment_status(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; allowed boolean;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status<>'discarded';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 allowed:=coalesce(r.status='draft' and v.mode='talaworks_managed' and r.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)
 and tw_identity.native_applicant_eligible(r.org_id,r.group_id)
 and exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots)
 and exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and d.enabled and d.verified_at is not null and d.mode=v.mode),false);
 return jsonb_build_object('submissionId',r.id,'revision',r.revision,'ruleVersion',r.rule_version,'canUpload',allowed,'slots',coalesce(v.slots,'[]'::jsonb),
 'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
 'status',case when c.id is not null and t.state='committed' then 'committed' when t.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,'attachmentId',c.id) order by x.created_at,x.id)
 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and x.applicant_id=a),'[]'::jsonb));
end $$;
-- File-enabled submission readiness predicate for future atomic submit; not a submit route.
create function tw_identity.require_committed_file_slots(p_submission uuid) returns void
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; f jsonb; n bigint;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 -- Caller must also acquire these locks in the same transaction as future submit.
 perform 1 from tw_identity.organizations where id=r.org_id and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=r.org_id and id=r.group_id and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft' for update;
 if not found or not tw_identity.native_applicant_eligible(r.org_id,r.group_id) then raise exception 'Access denied' using errcode='42501';end if;
 if r.rule_version<>(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id) then raise exception 'Rules changed' using errcode='40001';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 if not found or not exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots) then raise exception 'File rules unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=v.destination_id and enabled and verified_at is not null and mode=v.mode for update;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 if exists(select 1 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and (t.state is distinct from 'committed' or c.id is null or x.rule_version<>v.rule_version or x.destination_id<>v.destination_id)) then raise exception 'Unconfirmed attachments require reconciliation' using errcode='40001';end if;
 for f in select value from jsonb_array_elements(v.slots) loop
  select count(*) into n from tw_identity.attachment_reservations x join tw_identity.committed_attachments c on c.reservation_id=x.id join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
  where x.submission_id=r.id and x.applicant_id=a and x.rule_version=v.rule_version and x.destination_id=v.destination_id and x.slot_id=(f->>'slotId')::uuid and x.expected_bytes<=(f->>'maxBytes')::bigint and f->'allowedMimeTypes' ? x.expected_mime;
  if n<(f->>'minFiles')::int or n>(f->>'maxFiles')::int then raise exception 'Attachment count not satisfied' using errcode='22023';end if;
 end loop;
end $$;
revoke all on function tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.require_committed_file_slots(uuid) from public,anon,authenticated;
grant execute on function tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.record_attachment_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text) to tw_attachment_service;
grant execute on function tw_identity.my_attachment_status(uuid) to authenticated;
create function public.tw_d2_my_attachment_status(p_submission uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.my_attachment_status(p_submission)$$;
revoke all on function public.tw_d2_my_attachment_status(uuid) from public,anon,authenticated;
grant execute on function public.tw_d2_my_attachment_status(uuid) to authenticated;
-- No activation or file-enabled create/save/submit function. No raw read or cleanup grants.
commit;
