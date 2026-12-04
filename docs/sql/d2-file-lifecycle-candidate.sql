-- Private, ungranted lifecycle candidate after cleanup. Do not activate groups.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled) then raise exception 'D2 lifecycle requires all seven existing gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 then raise exception 'D2 lifecycle requires restricted attachment roles';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('require_file_lifecycle','file_rule_for_applicant','file_form','file_create_draft','file_draft_command')) then raise exception 'D2 lifecycle objects already exist';end if;
end $guard$;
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
-- Keep lifecycle operations private and ungranted until the separately reviewed service migration.
revoke all on function tw_identity.require_file_lifecycle(),tw_identity.file_rule_for_applicant(uuid,uuid),tw_identity.file_form(uuid,uuid),tw_identity.file_create_draft(uuid,uuid,integer,uuid),tw_identity.file_draft_command(uuid,integer,text,jsonb) from tw_attachment_cleanup;
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.require_file_lifecycle(),tw_identity.file_rule_for_applicant(uuid,uuid),tw_identity.file_form(uuid,uuid),tw_identity.file_create_draft(uuid,uuid,integer,uuid),tw_identity.file_draft_command(uuid,integer,text,jsonb) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_file_lifecycle','file_rule_for_applicant','file_form','file_create_draft','file_draft_command'))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('require_file_lifecycle','file_rule_for_applicant','file_form','file_create_draft','file_draft_command')) then raise exception 'D2 lifecycle function inventory invalid';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   for f in select p.oid,p.proname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_file_lifecycle','file_rule_for_applicant','file_form','file_create_draft','file_draft_command') loop
    if not f.prosecdef or has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 lifecycle function boundary failed: % %',r,f.proname;end if;
   end loop;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 lifecycle private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure)) then raise exception 'D2 lifecycle transfer role allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_cleanup_target(uuid)'::regprocedure,'tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)'::regprocedure)) then raise exception 'D2 lifecycle cleanup role allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled) then raise exception 'D2 lifecycle requires all eight gates disabled';end if;
end $guard$;
commit;
