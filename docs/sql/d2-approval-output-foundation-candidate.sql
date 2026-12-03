-- D2.13 foundation only; no output draft/upload/release RPCs or grants.
begin;
alter table tw_identity.data_intake_gate add column approval_output_enabled boolean not null default false;
create table tw_identity.approval_output_rule_versions(
 org_id uuid not null,group_id uuid not null,rule_version integer not null,
 policy text not null check(policy in ('status_only','optional_files','required_files')),
 destination_id uuid,slots jsonb not null default '[]'::jsonb,
 created_at timestamptz not null default now(),
 primary key(group_id,rule_version),
 foreign key(org_id,group_id,rule_version) references tw_identity.intake_rule_versions(org_id,group_id,version),
 foreign key(org_id,group_id,destination_id) references tw_identity.attachment_destinations(org_id,group_id,id),
 check(jsonb_typeof(slots)='array' and jsonb_array_length(slots)<=5),
 check((policy='status_only' and destination_id is null and slots='[]'::jsonb) or (policy<>'status_only' and destination_id is not null and jsonb_array_length(slots)>0))
);
alter table tw_identity.approval_output_rule_versions enable row level security;
revoke all on tw_identity.approval_output_rule_versions from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Independent output slots use the same conservative allowed-format and size limits;
-- no applicant file reservation is reclassified as a staff output.
create function tw_identity.validate_approval_output_slots(p_policy text,p_slots jsonb) returns void language plpgsql immutable set search_path='' as $$
declare f jsonb;mt jsonb;sid uuid;seen uuid[]:='{}';n numeric;lo bigint;hi bigint;types text[];required_count bigint:=0;
begin
 if p_policy is null or p_policy not in ('status_only','optional_files','required_files') or p_slots is null or jsonb_typeof(p_slots)<>'array' then raise exception 'Invalid output rule' using errcode='22023';end if;
 if jsonb_array_length(p_slots)>5 or (p_policy='status_only') is distinct from (jsonb_array_length(p_slots)=0) then raise exception 'Invalid output slots' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(p_slots) loop
  if jsonb_typeof(f)<>'object' then raise exception 'Invalid slot' using errcode='22023';end if;
  if (select array_agg(k order by k) from jsonb_object_keys(f) k) is distinct from array['allowedMimeTypes','label','maxBytes','maxFiles','minFiles','slotId'] or
  jsonb_typeof(f->'slotId') is distinct from 'string' or (f->>'slotId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
  jsonb_typeof(f->'label') is distinct from 'string' or length(btrim(f->>'label')) not between 1 and 80 or length(f->>'label')>80 or
  jsonb_typeof(f->'allowedMimeTypes') is distinct from 'array' or coalesce(jsonb_typeof(f->'maxBytes'),'missing') not in ('number','null') or
  jsonb_typeof(f->'minFiles') is distinct from 'number' or coalesce(jsonb_typeof(f->'maxFiles'),'missing') not in ('number','null') then raise exception 'Invalid slot' using errcode='22023';end if;
  sid:=(f->>'slotId')::uuid;
  if sid=any(seen) then raise exception 'Duplicate slot' using errcode='22023';end if;
  if f->>'slotId'<>sid::text then raise exception 'Noncanonical slot ID' using errcode='22023';end if;
  seen:=array_append(seen,sid);n:=(f->>'maxBytes')::numeric;
  if n is not null and (n<>trunc(n) or n not between 1 and 9007199254740991) then raise exception 'Invalid file size' using errcode='22023';end if;
  n:=(f->>'minFiles')::numeric;
  if n<>trunc(n) or n not between 0 and 9007199254740991 then raise exception 'Invalid minimum' using errcode='22023';end if;lo:=n::bigint;
  n:=(f->>'maxFiles')::numeric;
  if n is not null and (n<>trunc(n) or n not between 1 and 9007199254740991) then raise exception 'Invalid maximum' using errcode='22023';end if;hi:=n::bigint;
  required_count:=required_count+lo;
  if lo>hi or jsonb_array_length(f->'allowedMimeTypes') not between 1 and 9 then raise exception 'Invalid slot limits' using errcode='22023';end if;
  types:='{}';
  for mt in select value from jsonb_array_elements(f->'allowedMimeTypes') loop
   if jsonb_typeof(mt)<>'string' or (mt#>>'{}') not in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain') or (mt#>>'{}')=any(types) then raise exception 'Invalid file type' using errcode='22023';end if;
   types:=array_append(types,mt#>>'{}');
  end loop;
 end loop;

 if (p_policy='required_files' and required_count=0) or (p_policy='optional_files' and required_count<>0) then raise exception 'Invalid output minimum' using errcode='22023';end if;
end $$;
create function tw_identity.guard_approval_output_rule() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op<>'INSERT' then raise exception 'Output rule is immutable' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=new.org_id and status='active' for update;
 if not found then raise exception 'Organization unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.groups where id=new.group_id and org_id=new.org_id and status='paused' for update;
 if not found then raise exception 'Pause intake first' using errcode='42501';end if;
 if new.rule_version is distinct from (select max(version) from tw_identity.intake_rule_versions where org_id=new.org_id and group_id=new.group_id) or exists(select 1 from tw_identity.data_submissions where org_id=new.org_id and group_id=new.group_id and rule_version=new.rule_version) then raise exception 'Fresh unused rule version required' using errcode='40001';end if;
 perform tw_identity.validate_approval_output_slots(new.policy,new.slots);
 if new.policy<>'status_only' and not tw_identity.runtime_destination_registered(new.destination_id) then raise exception 'Output destination unavailable' using errcode='42501';end if;
 return new;
end $$;
create trigger approval_output_rule_immutable before insert or update or delete on tw_identity.approval_output_rule_versions for each row execute function tw_identity.guard_approval_output_rule();
-- Legacy approvals remain status-only by default. No file-policy approval may bypass
-- the future atomic output verification/release transaction, even if a fixture sets a gate.
create function tw_identity.guard_approval_output_decision() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.decision='approved' and exists(select 1 from tw_identity.data_submissions r join tw_identity.approval_output_rule_versions v on v.org_id=r.org_id and v.group_id=r.group_id and v.rule_version=r.rule_version where r.id=new.submission_id and v.policy<>'status_only') then raise exception 'File output release not implemented' using errcode='42501';end if;
 return new;
end $$;
create trigger approval_output_release_boundary before insert or update on tw_identity.data_case_workflow for each row execute function tw_identity.guard_approval_output_decision();
revoke all on function tw_identity.validate_approval_output_slots(text,jsonb),tw_identity.guard_approval_output_rule(),tw_identity.guard_approval_output_decision() from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No application publishing or output file operations. Existing absent rule = status_only.
commit;
