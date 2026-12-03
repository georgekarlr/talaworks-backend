-- Private, ungranted lifecycle candidate after cleanup. Do not activate groups.
begin;
alter table tw_identity.data_intake_gate add column file_lifecycle_enabled boolean not null default false;
create function tw_identity.require_file_lifecycle() returns void
language plpgsql stable security definer set search_path='' as $$
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled and file_lifecycle_enabled) then raise exception 'File intake unavailable' using errcode='42501';end if;
end $$;
create function tw_identity.file_rule_for_applicant(p_org uuid,p_group uuid) returns tw_identity.intake_rule_versions
language plpgsql stable security definer set search_path='' as $$
declare v tw_identity.intake_rule_versions%rowtype;
begin
 perform tw_identity.require_file_lifecycle();
 if not tw_identity.native_applicant_eligible(p_org,p_group) then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 if not found or not exists(select 1 from tw_identity.attachment_rule_versions x join tw_identity.group_attachment_plans p on p.org_id=x.org_id and p.group_id=x.group_id and p.mode=x.mode and p.destination_id=x.destination_id and p.slots=x.slots
 join tw_identity.attachment_destinations d on d.org_id=x.org_id and d.group_id=x.group_id and d.id=x.destination_id and d.mode=x.mode
 where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version and x.mode='talaworks_managed' and d.enabled and d.verified_at is not null) then raise exception 'File rules unavailable' using errcode='42501';end if;
 return v;
end $$;
create function tw_identity.file_form(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v tw_identity.intake_rule_versions%rowtype; x tw_identity.attachment_rule_versions%rowtype;
begin
 v:=tw_identity.file_rule_for_applicant(p_org,p_group);
 select * into strict x from tw_identity.attachment_rule_versions where org_id=p_org and group_id=p_group and rule_version=v.version;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'version',v.version,'instructions',v.instructions,'metadataFields',v.metadata_fields,'repeatPolicy',v.repeat_policy,'attachmentSlots',x.slots);
end $$;
create function tw_identity.file_create_draft(p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); v tw_identity.intake_rule_versions%rowtype; r tw_identity.data_submissions%rowtype;
begin
 perform tw_identity.require_data_intake();
 -- Applicant does not require organization membership. Lock organization then group,
 -- serializing against settings, role changes and other commits.
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 v:=tw_identity.file_rule_for_applicant(p_org,p_group);
 if p_version is null or p_version<>v.version then raise exception 'Rules changed' using errcode='40001';end if;
 if p_key is null then raise exception 'Invalid key' using errcode='22023';end if;
 select * into r from tw_identity.data_submissions where org_id=p_org and group_id=p_group and applicant_id=a and creation_key=p_key;
 if found then
  if r.rule_version<>p_version then raise exception 'Creation key conflict' using errcode='40001';end if;
  return tw_identity.data_submission_projection(r);
 end if;
 perform tw_identity.data_repeat_check(p_org,p_group,a,v.repeat_policy);
 if exists(select 1 from tw_identity.data_submissions where org_id=p_org and group_id=p_group and applicant_id=a and status='draft') then raise exception 'Existing draft' using errcode='40001';end if;
 insert into tw_identity.data_submissions(org_id,group_id,applicant_id,rule_version,creation_key) values(p_org,p_group,a,v.version,p_key) returning * into r;
 return tw_identity.data_submission_projection(r);
end $$;

create function tw_identity.file_draft_command(p_id uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; org uuid; grp uuid;
begin
 perform tw_identity.require_file_lifecycle();
 if p_command is null or p_command not in ('save','submit') or p_revision is null or p_revision<1 then raise exception 'Invalid command' using errcode='22023';end if;
 if p_command='submit' and p_values is not null then raise exception 'Submit saved values only' using errcode='22023';end if;
 select org_id,group_id into org,grp from tw_identity.data_submissions where id=p_id and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=org for update;
 perform 1 from tw_identity.groups where org_id=org and id=grp for update;
 select * into r from tw_identity.data_submissions where id=p_id and applicant_id=a for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 -- Same draft, same submitted result after a lost response. No second receipt.
 if r.status='submitted' and p_command='submit' and p_revision=r.revision-1 and exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=r.org_id and x.group_id=r.group_id and x.rule_version=r.rule_version) then return tw_identity.data_submission_projection(r);end if;
 if r.status<>'draft' or p_revision<>r.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 v:=tw_identity.file_rule_for_applicant(org,grp);
 if r.rule_version<>v.version then raise exception 'Rules changed; draft cannot be submitted under old rules' using errcode='40001';end if;
 if p_command='save' then
  perform tw_identity.validate_data_values(v.metadata_fields,p_values,false);
  update tw_identity.data_submissions set metadata_values=p_values,revision=revision+1,updated_at=now() where id=r.id returning * into r;
 else
  perform tw_identity.require_committed_file_slots(r.id);
  perform tw_identity.validate_data_values(v.metadata_fields,r.metadata_values,true);
  perform tw_identity.data_repeat_check(org,grp,a,v.repeat_policy);
  update tw_identity.data_submissions set status='submitted',receipt_id=gen_random_uuid(),submitted_at=now(),updated_at=now(),revision=revision+1 where id=r.id returning * into r;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,org,'data_submission_received',r.id);
 end if;
 return tw_identity.data_submission_projection(r);
end $$;


revoke all on function tw_identity.require_file_lifecycle(),tw_identity.file_rule_for_applicant(uuid,uuid),tw_identity.file_form(uuid,uuid),tw_identity.file_create_draft(uuid,uuid,integer,uuid),tw_identity.file_draft_command(uuid,integer,text,jsonb) from public,anon,authenticated,tw_attachment_service;
-- No public RPC, service grants, or file activation path. Existing D1 file-plan block retained.
commit;
