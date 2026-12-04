-- Candidate only, after D2 planning. No upload or activation RPC.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled)
 then raise exception 'D2 publication requires disabled intake, processing and planning gates';end if;
end $$;
alter table tw_identity.data_intake_gate add column attachment_reservations_enabled boolean not null default false;
create table tw_identity.attachment_rule_versions(
 org_id uuid not null,group_id uuid not null,rule_version integer not null,
 mode text not null check(mode in ('talaworks_managed','byos')),destination_id uuid not null,
 slots jsonb not null check(jsonb_typeof(slots)='array' and jsonb_array_length(slots) between 1 and 5),
 published_by uuid not null references tw_identity.principals(id),published_at timestamptz not null default now(),
 primary key(group_id,rule_version),unique(org_id,group_id,rule_version,destination_id),
 foreign key(org_id,group_id,rule_version) references tw_identity.intake_rule_versions(org_id,group_id,version),
 foreign key(org_id,group_id,destination_id) references tw_identity.attachment_destinations(org_id,group_id,id)
);
create index attachment_versions_destination on tw_identity.attachment_rule_versions(destination_id);
create index attachment_versions_actor on tw_identity.attachment_rule_versions(published_by);
create table tw_identity.attachment_reservations(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,group_id uuid not null,rule_version integer not null,destination_id uuid not null,
 submission_id uuid not null references tw_identity.data_submissions(id),applicant_id uuid not null references tw_identity.principals(id),
 slot_id uuid not null,request_key uuid not null,object_id uuid not null unique default gen_random_uuid(),
 expected_bytes bigint not null check(expected_bytes between 1 and 10485760),
 expected_sha256 text not null check(expected_sha256 ~ '^[0-9a-f]{64}$'),
 expected_mime text not null check(expected_mime in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain')),
 created_at timestamptz not null default now(),expires_at timestamptz not null,
 unique(submission_id,request_key),
 foreign key(org_id,group_id,rule_version,destination_id) references tw_identity.attachment_rule_versions(org_id,group_id,rule_version,destination_id),
 check(expires_at>created_at)
);
create index attachment_reservations_destination on tw_identity.attachment_reservations(destination_id);
create index attachment_reservations_slot on tw_identity.attachment_reservations(submission_id,slot_id);
create index attachment_reservations_actor on tw_identity.attachment_reservations(applicant_id);
alter table tw_identity.attachment_rule_versions enable row level security;
alter table tw_identity.attachment_reservations enable row level security;
revoke all on tw_identity.attachment_rule_versions,tw_identity.attachment_reservations from public,anon,authenticated;

create or replace function tw_identity.attachment_plan_detail(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g jsonb; p tw_identity.group_attachment_plans%rowtype; v tw_identity.intake_rule_versions%rowtype; s tw_identity.group_intake_settings%rowtype; latest integer; matches boolean; ready boolean;
begin
 perform tw_identity.require_attachment_planning();
 g:=tw_identity.group_directory_summary(p_org,p_group,a);
 if g->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501';end if;
 select * into p from tw_identity.group_attachment_plans where org_id=p_org and group_id=p_group;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 select * into s from tw_identity.group_intake_settings where org_id=p_org and group_id=p_group;
 select max(rule_version) into latest from tw_identity.attachment_rule_versions where org_id=p_org and group_id=p_group;
 matches:=exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version and x.destination_id=p.destination_id and x.mode=p.mode and x.slots=p.slots);
 ready:=coalesce(p.mode<>'none' and p.destination_id is not null and v.version is not null and v.instructions=s.instructions and v.metadata_fields=s.metadata_fields and
 exists(select 1 from tw_identity.attachment_destinations d where d.org_id=p_org and d.group_id=p_group and d.id=p.destination_id and d.mode=p.mode and d.enabled and d.verified_at is not null)
 and not exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version)
 and not exists(select 1 from tw_identity.data_submissions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version),false);
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,
 'canEdit',g->>'myRole'='Owner' and g->>'status'='paused','mode',coalesce(p.mode,'none'),'destinationId',p.destination_id,
 'slots',coalesce(p.slots,'[]'::jsonb),'uploadsAvailable',false,'currentRuleVersion',v.version,'publishedAttachmentVersion',latest,'publicationMatchesPlan',matches,'canPublish',g->>'myRole'='Owner' and g->>'status'='paused' and ready,
 'destinations',coalesce((select jsonb_agg(jsonb_build_object('destinationId',d.id,'mode',d.mode,'label',d.label,'ready',d.enabled and d.verified_at is not null) order by d.label,d.id)
 from tw_identity.attachment_destinations d where d.org_id=p_org and d.group_id=p_group),'[]'::jsonb));
end $$;

create function tw_identity.publish_attachment_rules(p_org uuid,p_group uuid,p_revision integer,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); d jsonb; p tw_identity.group_attachment_plans%rowtype; v integer;
begin
 perform tw_identity.require_attachment_planning();
 perform tw_identity.group_directory_lock(p_org,a);
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group for update;
 d:=tw_identity.attachment_plan_detail(p_org,p_group);
 if p_confirm is distinct from true then raise exception 'Confirmation required' using errcode='22023';end if;
 if p_revision is null or p_revision<>(d->>'revision')::integer then raise exception 'Revision conflict' using errcode='40001';end if;
 if not (d->>'canPublish')::boolean then raise exception 'Publication unavailable' using errcode='42501';end if;
 select * into strict p from tw_identity.group_attachment_plans where org_id=p_org and group_id=p_group;
 -- Serialize with registry state changes. No raw endpoint or key in snapshot.
 perform 1 from tw_identity.attachment_destinations where org_id=p_org and group_id=p_group and id=p.destination_id and mode=p.mode and enabled and verified_at is not null for update;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 v:=(d->>'currentRuleVersion')::integer;
 -- Draft creation and publication share the org/group locks. Even discarded records pin their mode.
 if exists(select 1 from tw_identity.data_submissions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=v) then raise exception 'Publish a fresh metadata rule version' using errcode='40001';end if;
 insert into tw_identity.attachment_rule_versions(org_id,group_id,rule_version,mode,destination_id,slots,published_by)
 values(p_org,p_group,v,p.mode,p.destination_id,p.slots,a);
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'attachment_rules_published',p_group,p_revision+1);
 return tw_identity.attachment_plan_detail(p_org,p_group);
end $$;

-- Restricted future service entry point, never granted to application roles. All records remain
-- charged against reservation capacity, including expired ones, until a later verified cleanup
-- and committed-object ledger exist. No release, commit, signing or transfer in this increment.
create function tw_identity.reserve_attachment(p_submission uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns tw_identity.attachment_reservations
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); org uuid; grp uuid; draft tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; dst tw_identity.attachment_destinations%rowtype; prior tw_identity.attachment_reservations%rowtype; slot jsonb; used numeric; n bigint;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled) then raise exception 'Reservations unavailable' using errcode='42501';end if;
 if p_submission is null or p_slot is null or p_key is null or p_bytes is null or p_bytes not between 1 and 10485760 or p_mime is null or p_mime not in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain') or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' then raise exception 'Invalid reservation' using errcode='22023';end if;
 select org_id,group_id into org,grp from tw_identity.data_submissions where id=p_submission and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=org and id=grp and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into draft from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft' for update;
 if not found or not tw_identity.native_applicant_eligible(org,grp) then raise exception 'Access denied' using errcode='42501';end if;
 if p_revision is null or p_revision<>draft.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 if draft.rule_version<>(select max(version) from tw_identity.intake_rule_versions where org_id=org and group_id=grp) then raise exception 'Rules changed' using errcode='40001';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=org and group_id=grp and rule_version=draft.rule_version;
 if not found or not exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=org and p.group_id=grp and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots) then raise exception 'File rules unavailable' using errcode='42501';end if;
 select f into slot from jsonb_array_elements(v.slots) f where (f->>'slotId')::uuid=p_slot;
 if not found or p_bytes>coalesce((slot->>'maxBytes')::bigint,9223372036854775807::bigint) or not (slot->'allowedMimeTypes' ? p_mime) then raise exception 'Slot constraints' using errcode='22023';end if;
 select * into dst from tw_identity.attachment_destinations where org_id=org and group_id=grp and id=v.destination_id and mode=v.mode and enabled and verified_at is not null for update;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 select * into prior from tw_identity.attachment_reservations where submission_id=p_submission and request_key=p_key;
 if found then
  if prior.slot_id<>p_slot or prior.expected_bytes<>p_bytes or prior.expected_mime<>p_mime or prior.expected_sha256<>p_sha256 or prior.expires_at<=clock_timestamp() then raise exception 'Reservation key conflict or expired' using errcode='40001';end if;
  return prior;
 end if;
 select count(*) into n from tw_identity.attachment_reservations where submission_id=p_submission and slot_id=p_slot;
 if n>=coalesce((slot->>'maxFiles')::bigint,9223372036854775807::bigint) then raise exception 'Slot capacity exceeded' using errcode='40001';end if;
 select coalesce(sum(expected_bytes),0) into used from tw_identity.attachment_reservations where destination_id=dst.id;
 if used+p_bytes>dst.quota_bytes then raise exception 'Storage capacity exceeded' using errcode='40001';end if;
 insert into tw_identity.attachment_reservations(org_id,group_id,rule_version,destination_id,submission_id,applicant_id,slot_id,request_key,expected_bytes,expected_sha256,expected_mime,expires_at)
 values(org,grp,v.rule_version,dst.id,p_submission,a,p_slot,p_key,p_bytes,p_sha256,p_mime,clock_timestamp()+interval '5 minutes') returning * into prior;
 return prior;
end $$;
revoke all on function tw_identity.publish_attachment_rules(uuid,uuid,integer,boolean),tw_identity.reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text) from public,anon,authenticated;
grant execute on function tw_identity.publish_attachment_rules(uuid,uuid,integer,boolean) to authenticated;
create function public.tw_d2_publish_attachment_rules(p_org uuid,p_group uuid,p_revision integer,p_confirm boolean) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.publish_attachment_rules(p_org,p_group,p_revision,p_confirm)$$;
revoke all on function public.tw_d2_publish_attachment_rules(uuid,uuid,integer,boolean) from public,anon,authenticated;
grant execute on function public.tw_d2_publish_attachment_rules(uuid,uuid,integer,boolean) to authenticated;
-- Prevent legacy data-only activation/submit even if a published file plan is later cleared.
create or replace function tw_identity.data_intake_control(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g jsonb; s tw_identity.group_intake_settings%rowtype; v tw_identity.intake_rule_versions%rowtype; ready boolean;
begin
 perform tw_identity.require_data_processing();
 g:=tw_identity.group_directory_summary(p_org,p_group,a);
 if g->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501';end if;
 select * into s from tw_identity.group_intake_settings where org_id=p_org and group_id=p_group;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 ready:=coalesce(v.version is not null and v.instructions=s.instructions and v.metadata_fields=s.metadata_fields and jsonb_array_length(s.metadata_fields)>0 and
 (s.eligibility_mode='open_authenticated' or exists(select 1 from tw_identity.group_applicants x join tw_identity.principals p on p.id=x.principal_id join auth.users u on u.id=p.id join tw_identity.identities i on i.principal_id=p.id
 where x.org_id=p_org and x.group_id=p_group and p.state='active' and u.email_confirmed_at is not null and not u.is_anonymous and u.email is not null and (u.banned_until is null or u.banned_until<now()) and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=p.id::text and i.status='active')),false);
 ready:=ready and not exists(select 1 from tw_identity.group_attachment_plans where org_id=p_org and group_id=p_group and mode<>'none');
 ready:=ready and not exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version);
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,'status',g->>'status','publishedVersion',v.version,
 'repeatPolicy',v.repeat_policy,'canOpen',g->>'status'='paused' and ready,'canPause',g->>'status'='active');
end $$;


create or replace function tw_identity.data_rule_for_applicant(p_org uuid,p_group uuid) returns tw_identity.intake_rule_versions
language plpgsql stable security definer set search_path='' as $$
declare v tw_identity.intake_rule_versions%rowtype;
begin
 perform tw_identity.require_data_intake();
 if not tw_identity.native_applicant_eligible(p_org,p_group) then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 if not found then raise exception 'Intake unavailable' using errcode='42501';end if;
 if exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=p_org and p.group_id=p_group and p.mode<>'none') or exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version) then raise exception 'File intake unavailable' using errcode='42501';end if;
 return v;
end $$;

-- Explicitly preserve existing replacement ACLs and prevent implicit service-role grants.
revoke all on function tw_identity.attachment_plan_detail(uuid,uuid),tw_identity.data_intake_control(uuid,uuid),tw_identity.data_rule_for_applicant(uuid,uuid) from public,anon,authenticated;
grant execute on function tw_identity.attachment_plan_detail(uuid,uuid),tw_identity.data_intake_control(uuid,uuid) to authenticated;
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.attachment_rule_versions,tw_identity.attachment_reservations from service_role';
  execute 'revoke all on function tw_identity.attachment_plan_detail(uuid,uuid),tw_identity.publish_attachment_rules(uuid,uuid,integer,boolean),tw_identity.reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.data_intake_control(uuid,uuid),tw_identity.data_rule_for_applicant(uuid,uuid) from service_role';
  execute 'revoke all on function public.tw_d2_publish_attachment_rules(uuid,uuid,integer,boolean) from service_role';
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where ((n.nspname='public' and p.proname='tw_d2_publish_attachment_rules') or (n.nspname='tw_identity' and p.proname in ('attachment_plan_detail','publish_attachment_rules','reserve_attachment','data_intake_control','data_rule_for_applicant'))) and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D2 publication service role boundary failed';end if;
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='tw_d2_publish_attachment_rules')<>1
 or (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('attachment_plan_detail','publish_attachment_rules','reserve_attachment','data_intake_control','data_rule_for_applicant'))<>5
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='tw_d2_publish_attachment_rules'
  and (p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or not has_function_privilege('authenticated',p.oid,'EXECUTE')))
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('attachment_plan_detail','publish_attachment_rules','reserve_attachment','data_intake_control','data_rule_for_applicant')
  and (not p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or has_function_privilege('authenticated',p.oid,'EXECUTE') is distinct from (p.proname in ('attachment_plan_detail','publish_attachment_rules','data_intake_control'))))
 then raise exception 'D2 publication RPC boundary failed';end if;
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('attachment_rule_versions','attachment_reservations'))<>2
 or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and (not c.relrowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
 then raise exception 'D2 publication private table boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled)
 then raise exception 'D2 publication gates must remain disabled';end if;
end $$;
commit;
