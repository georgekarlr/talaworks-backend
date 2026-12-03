-- D3: private multi-step workflow foundation. Apply only to a disposable DB.
-- No change to D1/D2 behavior, no public command or live activation.
begin;
alter table tw_identity.data_intake_gate
 add column workflow_instances_enabled boolean not null default false,
 add column workflow_owner_deletion_enabled boolean not null default false;

create table tw_identity.workflow_versions(
 org_id uuid not null,group_id uuid not null,version integer not null check(version>0),
 title text not null check(length(btrim(title)) between 1 and 80),
 published_by uuid not null references tw_identity.principals(id),
 published_at timestamptz not null default now(),
 primary key(org_id,group_id,version),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create table tw_identity.workflow_steps(
 org_id uuid not null,group_id uuid not null,version integer not null,
 id uuid not null,position integer not null check(position>0),
 title text not null check(length(btrim(title)) between 1 and 80),
 allow_additional boolean not null default false,
 primary key(org_id,group_id,version,id),unique(org_id,group_id,version,position),
 foreign key(org_id,group_id,version) references tw_identity.workflow_versions(org_id,group_id,version)
);
-- A published step can have one primary form plus approved supplementary
-- templates. Dynamic requests will use separately immutable scoped snapshots.
create table tw_identity.workflow_forms(
 org_id uuid not null,group_id uuid not null,version integer not null,step_id uuid not null,
 id uuid not null,purpose text not null check(purpose in ('primary','additional')),
 definition jsonb not null check(jsonb_typeof(definition)='object' and octet_length(definition::text)<=65536),
 primary key(org_id,group_id,version,step_id,id),unique(org_id,group_id,version,step_id,id,purpose),
 foreign key(org_id,group_id,version,step_id) references tw_identity.workflow_steps(org_id,group_id,version,id)
);
create unique index workflow_one_primary_form on tw_identity.workflow_forms(org_id,group_id,version,step_id) where purpose='primary';
-- Same-organization, version-pinned destination. Cross-group routes must
-- later obtain explicit destination-owner acceptance and applicant eligibility.
create table tw_identity.workflow_routes(
 org_id uuid not null,group_id uuid not null,version integer not null,step_id uuid not null,
 id uuid not null,kind text not null check(kind in ('next_step','next_group','approve','reject')),
 target_group_id uuid,target_version integer,target_step_id uuid,
 primary key(org_id,group_id,version,step_id,id),
 foreign key(org_id,group_id,version,step_id) references tw_identity.workflow_steps(org_id,group_id,version,id),
 foreign key(org_id,target_group_id,target_version,target_step_id) references tw_identity.workflow_steps(org_id,group_id,version,id),
 check((kind in ('approve','reject') and target_group_id is null and target_version is null and target_step_id is null)
 or (kind='next_step' and target_group_id is not null and target_group_id=group_id and target_version is not null and target_version=version and target_step_id is not null and target_step_id<>step_id)
 or (kind='next_group' and target_group_id is not null and target_group_id<>group_id and target_version is not null and target_step_id is not null))
);
-- Journey identity is separate from a group visit: no automatic data sharing.
create table tw_identity.workflow_applications(
 id uuid primary key default gen_random_uuid(),org_id uuid not null references tw_identity.organizations(id),
 applicant_id uuid not null references tw_identity.principals(id),
 creation_key uuid not null,created_at timestamptz not null default now(),
 unique(org_id,id),unique(org_id,applicant_id,creation_key)
);
create table tw_identity.workflow_visits(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,application_id uuid not null,
 group_id uuid not null,version integer not null,visit_number integer not null check(visit_number>0),
 revision integer not null default 1 check(revision>0),
 state text not null default 'active' check(state in ('active','transferred','approved','rejected')),
 created_at timestamptz not null default now(),
 unique(org_id,id),unique(org_id,group_id,version,id),unique(application_id,visit_number),
 foreign key(org_id,application_id) references tw_identity.workflow_applications(org_id,id),
 foreign key(org_id,group_id,version) references tw_identity.workflow_versions(org_id,group_id,version)
);
create unique index workflow_one_active_visit on tw_identity.workflow_visits(application_id) where state='active';
create table tw_identity.workflow_step_instances(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,group_id uuid not null,version integer not null,
 visit_id uuid not null,step_id uuid not null,sequence integer not null check(sequence>0),
 revision integer not null default 1 check(revision>0),
 state text not null default 'awaiting_submission' check(state in ('awaiting_submission','in_review','completed','rejected')),
 created_at timestamptz not null default now(),
 unique(org_id,group_id,version,visit_id,step_id,id),unique(visit_id,sequence),
 foreign key(org_id,group_id,version,visit_id) references tw_identity.workflow_visits(org_id,group_id,version,id),
 foreign key(org_id,group_id,version,step_id) references tw_identity.workflow_steps(org_id,group_id,version,id)
);
create unique index workflow_one_open_step on tw_identity.workflow_step_instances(visit_id) where state in ('awaiting_submission','in_review');
-- Primary and supplementary units have their own draft and form snapshot.
-- Attachment ownership bridge will use this exact unit scope; never accept
-- browser-provided storage IDs as committed evidence.
create table tw_identity.workflow_submission_units(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,group_id uuid not null,version integer not null,
 visit_id uuid not null,step_id uuid not null,step_instance_id uuid not null,
 form_id uuid not null,kind text not null check(kind in ('primary','additional')),
 required boolean not null,requested_by uuid references tw_identity.principals(id),
 request_key uuid not null,revision integer not null default 1 check(revision>0),
 state text not null default 'awaiting_submission' check(state in ('awaiting_submission','draft','submitted','accepted','cancelled')),
 answers jsonb not null default '{}'::jsonb check(jsonb_typeof(answers)='object' and octet_length(answers::text)<=12000),
 created_at timestamptz not null default now(),submitted_at timestamptz,
 unique(visit_id,id),unique(step_instance_id,request_key),
 foreign key(org_id,group_id,version,visit_id,step_id,step_instance_id) references tw_identity.workflow_step_instances(org_id,group_id,version,visit_id,step_id,id),
 foreign key(org_id,group_id,version,step_id,form_id,kind) references tw_identity.workflow_forms(org_id,group_id,version,step_id,id,purpose),
 check((kind='primary' and required and requested_by is null) or (kind='additional' and requested_by is not null)),
 check((state in ('submitted','accepted') and submitted_at is not null) or (state in ('awaiting_submission','draft','cancelled') and submitted_at is null))
);
create unique index workflow_one_primary_unit on tw_identity.workflow_submission_units(step_instance_id) where kind='primary';
create index workflow_units_visit on tw_identity.workflow_submission_units(visit_id,id);
-- Group-visit-scoped chat; system events are structured, not free-text
-- messages pretending to be official status. No cross-group chat visibility.
create table tw_identity.workflow_chat_entries(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,visit_id uuid not null,
 sender_id uuid references tw_identity.principals(id),
 kind text not null check(kind in ('message','submission_requested','submission_received','submission_accepted','status_changed','step_changed','group_changed')),
 body text,submission_unit_id uuid,official_status text,
 created_at timestamptz not null default now(),
 foreign key(org_id,visit_id) references tw_identity.workflow_visits(org_id,id),
 foreign key(visit_id,submission_unit_id) references tw_identity.workflow_submission_units(visit_id,id),
 check((kind='message' and sender_id is not null and body is not null and length(btrim(body)) between 1 and 2000 and submission_unit_id is null and official_status is null)
 or (kind in ('submission_requested','submission_received','submission_accepted') and body is null and submission_unit_id is not null and official_status is null)
 or (kind in ('status_changed','step_changed','group_changed') and body is null and submission_unit_id is null and official_status is not null and official_status in ('awaiting_submission','in_review','completed','transferred','approved','rejected')))
);
create index workflow_chat_page on tw_identity.workflow_chat_entries(visit_id,created_at,id);

-- Group owner controls only the group's visit, never other groups' records.
-- A pending request freezes the visit. Future deletion worker must inventory
-- every attached object/generation, prove absence, erase content and retain
-- only a minimal non-content tombstone. No destructive path in this migration.
create table tw_identity.workflow_owner_deletions(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,group_id uuid not null,version integer not null,visit_id uuid not null unique,
 requested_by uuid not null references tw_identity.principals(id),request_key uuid not null,
 requested_revision integer not null check(requested_revision>0),
 requested_at timestamptz not null default clock_timestamp(),
 foreign key(org_id,group_id,version,visit_id) references tw_identity.workflow_visits(org_id,group_id,version,id),
 unique(org_id,group_id,requested_by,request_key)
);
do $$declare t text;begin
 foreach t in array array['workflow_versions','workflow_steps','workflow_forms','workflow_routes','workflow_applications','workflow_visits','workflow_step_instances','workflow_submission_units','workflow_chat_entries','workflow_owner_deletions'] loop
  execute format('alter table tw_identity.%I enable row level security',t);
  execute format('revoke all on tw_identity.%I from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup',t);
 end loop;
end $$;
create function tw_identity.workflow_require_visit_mutable(p_visit uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.workflow_visits where id=p_visit for update;
 if not found or exists(select 1 from tw_identity.workflow_owner_deletions where visit_id=p_visit) then raise exception 'Workflow visit unavailable' using errcode='42501';end if;
end $$;
create function tw_identity.workflow_guard_child() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='UPDATE' then
  if new.visit_id is distinct from old.visit_id or new.id is distinct from old.id or new.org_id is distinct from old.org_id then raise exception 'Workflow scope immutable' using errcode='42501';end if;
  if tg_table_name='workflow_step_instances' and (to_jsonb(new)-array['revision','state']) is distinct from (to_jsonb(old)-array['revision','state']) then raise exception 'Step scope immutable' using errcode='42501';end if;
  if tg_table_name='workflow_submission_units' and (to_jsonb(new)-array['revision','state','answers','submitted_at']) is distinct from (to_jsonb(old)-array['revision','state','answers','submitted_at']) then raise exception 'Submission scope immutable' using errcode='42501';end if;
 end if;
 perform tw_identity.workflow_require_visit_mutable(new.visit_id);
 return new;
end $$;
create trigger workflow_step_write_guard before insert or update on tw_identity.workflow_step_instances for each row execute function tw_identity.workflow_guard_child();
create trigger workflow_unit_write_guard before insert or update on tw_identity.workflow_submission_units for each row execute function tw_identity.workflow_guard_child();
create trigger workflow_chat_write_guard before insert on tw_identity.workflow_chat_entries for each row execute function tw_identity.workflow_guard_child();
create function tw_identity.workflow_guard_visit() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' then raise exception 'Dedicated deletion required' using errcode='42501';end if;
 if (to_jsonb(new)-array['revision','state']) is distinct from (to_jsonb(old)-array['revision','state']) or exists(select 1 from tw_identity.workflow_owner_deletions where visit_id=old.id) then raise exception 'Workflow visit immutable or frozen' using errcode='42501';end if;
 return new;
end $$;
create trigger workflow_visit_guard before update or delete on tw_identity.workflow_visits for each row execute function tw_identity.workflow_guard_visit();
create function tw_identity.workflow_immutable_record() returns trigger language plpgsql set search_path='' as $$
begin raise exception 'Workflow record immutable' using errcode='42501';end $$;
create trigger workflow_version_immutable before update or delete on tw_identity.workflow_versions for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_step_definition_immutable before update or delete on tw_identity.workflow_steps for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_form_immutable before update or delete on tw_identity.workflow_forms for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_route_immutable before update or delete on tw_identity.workflow_routes for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_chat_immutable before update or delete on tw_identity.workflow_chat_entries for each row execute function tw_identity.workflow_immutable_record();
create trigger workflow_deletion_immutable before update or delete on tw_identity.workflow_owner_deletions for each row execute function tw_identity.workflow_immutable_record();
-- Owner-only, independent default-false deletion gate. Request, not erasure.
-- Confirm the precise visit and current revision. Replay same key is safe.
create function tw_identity.workflow_request_owner_deletion(p_org uuid,p_group uuid,p_visit uuid,p_revision integer,p_key uuid,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;d tw_identity.workflow_owner_deletions%rowtype;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_owner_deletion_enabled for share;
 if not found then raise exception 'Owner deletion unavailable' using errcode='42501';end if;
 if p_confirm is distinct from true or p_key is null or p_revision is null or p_revision<1 then raise exception 'Explicit confirmation required' using errcode='22023';end if;
 perform tw_identity.group_directory_lock(p_org,a);
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and owner_id=a for update;
 if not found or tw_identity.data_staff_role(p_org,p_group,a) is distinct from 'Owner' then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.workflow_visits where id=p_visit and org_id=p_org and group_id=p_group for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into d from tw_identity.workflow_owner_deletions where visit_id=v.id;
 if found then
  if d.requested_by is distinct from a or d.request_key is distinct from p_key or d.requested_revision is distinct from p_revision then raise exception 'Deletion already requested' using errcode='40001';end if;
 else
  if v.revision is distinct from p_revision or v.revision>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
  update tw_identity.workflow_visits set revision=revision+1 where id=v.id;
  insert into tw_identity.workflow_owner_deletions(org_id,group_id,version,visit_id,requested_by,request_key,requested_revision)
   values(v.org_id,v.group_id,v.version,v.id,a,p_key,p_revision) returning * into d;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'workflow_owner_deletion_requested',v.id);
 end if;
 return jsonb_build_object('visitId',v.id,'requestId',d.id,'state','deletion_pending','revision',d.requested_revision+1);
end $$;
revoke all on function tw_identity.workflow_require_visit_mutable(uuid),tw_identity.workflow_guard_child(),tw_identity.workflow_guard_visit(),tw_identity.workflow_immutable_record(),tw_identity.workflow_request_owner_deletion(uuid,uuid,uuid,integer,uuid,boolean) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
