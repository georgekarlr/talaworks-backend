-- D1 data intake production-review candidate, after C3 intake configuration.
-- Apply once after baseline review; intake remains disabled.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
-- HTTP flags are not authorization: direct authenticated RPC calls must also be gated.
create table tw_identity.data_intake_gate(singleton boolean primary key default true check(singleton),enabled boolean not null default false);
insert into tw_identity.data_intake_gate(singleton,enabled) values(true,false);
create table tw_identity.intake_rule_versions(
 org_id uuid not null,group_id uuid not null,version integer not null check(version>0),
 instructions text not null,metadata_fields jsonb not null,
 repeat_policy text not null check(repeat_policy in ('no_repeat','after_closure','concurrent')),
 published_by uuid not null references tw_identity.principals(id),published_at timestamptz not null default now(),
 primary key(group_id,version),unique(org_id,group_id,version),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create table tw_identity.data_submissions(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,group_id uuid not null,
 applicant_id uuid not null references tw_identity.principals(id),rule_version integer not null,
 creation_key uuid not null,revision integer not null default 1 check(revision>0),
 status text not null default 'draft' check(status in ('draft','submitted','discarded')),
 metadata_values jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata_values)='object'),
 created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 submitted_at timestamptz,receipt_id uuid unique,
 unique(org_id,group_id,applicant_id,creation_key),
 foreign key(org_id,group_id,rule_version) references tw_identity.intake_rule_versions(org_id,group_id,version),
 check((status='draft' and submitted_at is null and receipt_id is null) or
 (status='submitted' and submitted_at is not null and receipt_id is not null) or
 (status='discarded' and submitted_at is null and receipt_id is null and metadata_values='{}'::jsonb))
);
create unique index data_one_draft on tw_identity.data_submissions(group_id,applicant_id) where status='draft';
create index data_applicant_history on tw_identity.data_submissions(applicant_id,created_at desc);
create index data_group_history on tw_identity.data_submissions(org_id,group_id,status);
create index intake_versions_publisher on tw_identity.intake_rule_versions(published_by);
do $$ declare t text;begin
 foreach t in array array['data_intake_gate','intake_rule_versions','data_submissions'] loop
 execute format('alter table tw_identity.%I enable row level security',t);
 execute format('revoke all on tw_identity.%I from public,anon,authenticated',t);
 end loop;
end $$;

create function tw_identity.require_data_intake() returns void
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled) then
 raise exception 'Data intake disabled' using errcode='42501';end if;
end $$;

create function tw_identity.publish_data_rules(p_org uuid,p_group uuid,p_revision integer,p_repeat text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g tw_identity.groups%rowtype; s tw_identity.group_intake_settings%rowtype; v integer; summary jsonb;
begin
 perform tw_identity.require_data_intake();
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.status<>'paused' then raise exception 'Pause intake before publishing' using errcode='42501';end if;
 summary:=tw_identity.group_directory_summary(p_org,p_group,a);
 if summary->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501';end if;
 if p_revision is null or p_revision<>g.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 if p_repeat is null or p_repeat not in ('no_repeat','after_closure','concurrent') then raise exception 'Invalid repeat policy' using errcode='22023';end if;
 select * into s from tw_identity.group_intake_settings where org_id=p_org and group_id=p_group;
 if not found or jsonb_array_length(s.metadata_fields)=0 then raise exception 'At least one field required' using errcode='22023';end if;
 select coalesce(max(version),0)+1 into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group;
 -- No update/delete path for published versions. Publishing never opens intake.
 insert into tw_identity.intake_rule_versions(org_id,group_id,version,instructions,metadata_fields,repeat_policy,published_by)
 values(p_org,p_group,v,s.instructions,s.metadata_fields,p_repeat,a);
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'data_rules_published',p_group,g.revision+1);
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'version',v,'revision',g.revision+1,'repeatPolicy',p_repeat,'intakeOpened',false);
end $$;

-- Candidate deliberately has no activation endpoint. Only an authorized operator
-- in an isolated fixture may mark a group active for testing.
create function tw_identity.data_rule_for_applicant(p_org uuid,p_group uuid) returns tw_identity.intake_rule_versions
language plpgsql stable security definer set search_path='' as $$
declare v tw_identity.intake_rule_versions%rowtype;
begin
 perform tw_identity.require_data_intake();
 if not tw_identity.native_applicant_eligible(p_org,p_group) then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 if not found then raise exception 'Intake unavailable' using errcode='42501';end if;
 return v;
end $$;
create function tw_identity.data_form(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v tw_identity.intake_rule_versions%rowtype;
begin
 v:=tw_identity.data_rule_for_applicant(p_org,p_group);
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'version',v.version,'instructions',v.instructions,'metadataFields',v.metadata_fields,'repeatPolicy',v.repeat_policy);
end $$;

create function tw_identity.validate_data_values(p_fields jsonb,p_values jsonb,p_complete boolean) returns void
language plpgsql set search_path='' as $$
declare f jsonb; k text; x jsonb; kind text; txt text; meaningful boolean:=false; d date;
begin
 if p_values is null or jsonb_typeof(p_values)<>'object' or octet_length(p_values::text)>12000 then raise exception 'Invalid metadata' using errcode='22023';end if;
 if exists(select 1 from jsonb_object_keys(p_values) key where not exists(select 1 from jsonb_array_elements(p_fields) field where field->>'id'=key)) then
 raise exception 'Unknown metadata field' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(p_fields) loop
  k:=f->>'id';x:=p_values->k;kind:=f->>'type';
  if x is null or x='null'::jsonb then
   if p_complete and (f->>'required')::boolean then raise exception 'Required field missing' using errcode='22023';end if;
   continue;
  end if;
  if kind in ('short_text','long_text') then
   if jsonb_typeof(x)<>'string' then raise exception 'Invalid text' using errcode='22023';end if;
   txt:=x#>>'{}';
   if length(txt)>(case when kind='short_text' then 200 else 2000 end) then raise exception 'Text too long' using errcode='22023';end if;
   if txt !~ '[^[:space:]]' then
    if p_complete and (f->>'required')::boolean then raise exception 'Required field missing' using errcode='22023';end if;
   else meaningful:=true;end if;
  elsif kind='number' then
   if jsonb_typeof(x)<>'number' then raise exception 'Invalid number' using errcode='22023';end if;
   if abs((x#>>'{}')::numeric)>1000000000000 then raise exception 'Number outside supported range' using errcode='22023';end if;
   meaningful:=true;
  elsif kind='date' then
   if jsonb_typeof(x)<>'string' or (x#>>'{}') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid date' using errcode='22023';end if;
   begin
    d:=(x#>>'{}')::date;
    if to_char(d,'YYYY-MM-DD')<>(x#>>'{}') then raise exception 'Invalid date' using errcode='22023';end if;
   exception when invalid_datetime_format or datetime_field_overflow then raise exception 'Invalid date' using errcode='22023';end;
   meaningful:=true;
  else raise exception 'Unsupported field' using errcode='22023';end if;
 end loop;
 if p_complete and not meaningful then raise exception 'Meaningful intake required' using errcode='22023';end if;
end $$;

create function tw_identity.data_submission_projection(p_row tw_identity.data_submissions) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('submissionId',p_row.id,'organizationId',p_row.org_id,'groupId',p_row.group_id,
 'ruleVersion',p_row.rule_version,'revision',p_row.revision,'status',p_row.status,'values',p_row.metadata_values,
 'createdAt',p_row.created_at,'updatedAt',p_row.updated_at,'submittedAt',p_row.submitted_at,'receiptId',p_row.receipt_id)
$$;
create function tw_identity.data_repeat_check(p_org uuid,p_group uuid,p_actor uuid,p_policy text) returns void
language plpgsql stable security definer set search_path='' as $$
begin
 -- There is no terminal closure command yet: after_closure remains blocked after first submission.
 if p_policy<>'concurrent' and exists(select 1 from tw_identity.data_submissions where org_id=p_org and group_id=p_group and applicant_id=p_actor and status='submitted') then
 raise exception 'Repeat not currently permitted' using errcode='40001';end if;
end $$;
create function tw_identity.data_create_draft(p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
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
 v:=tw_identity.data_rule_for_applicant(p_org,p_group);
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
create function tw_identity.data_my_submission(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype;
begin
 perform tw_identity.require_data_intake();
 select * into r from tw_identity.data_submissions where id=p_id and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 return tw_identity.data_submission_projection(r);
end $$;
create function tw_identity.data_my_list() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 perform tw_identity.require_data_intake();
 return jsonb_build_object('items',coalesce((select jsonb_agg(tw_identity.data_submission_projection(q) order by q.created_at desc,q.id) from
 (select * from tw_identity.data_submissions where applicant_id=a and status<>'discarded' order by created_at desc,id limit 100) q),'[]'::jsonb));
end $$;
create function tw_identity.data_draft_command(p_id uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; org uuid; grp uuid;
begin
 perform tw_identity.require_data_intake();
 if p_command is null or p_command not in ('save','submit','discard') or p_revision is null or p_revision<1 then raise exception 'Invalid command' using errcode='22023';end if;
 if p_command in ('submit','discard') and p_values is not null then raise exception 'Submit saved values only' using errcode='22023';end if;
 select org_id,group_id into org,grp from tw_identity.data_submissions where id=p_id and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=org for update;
 perform 1 from tw_identity.groups where org_id=org and id=grp for update;
 select * into r from tw_identity.data_submissions where id=p_id and applicant_id=a for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 -- Same draft, same submitted result after a lost response. No second receipt.
 if r.status='submitted' and p_command='submit' and p_revision=r.revision-1 then return tw_identity.data_submission_projection(r);end if;
 if r.status='discarded' and p_command='discard' and p_revision=r.revision-1 then return tw_identity.data_submission_projection(r);end if;
 if r.status<>'draft' or p_revision<>r.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 -- A draft owner can discard obsolete or no-longer-eligible drafts; preserve the retry key.
 if p_command='discard' then
  update tw_identity.data_submissions set status='discarded',metadata_values='{}'::jsonb,revision=revision+1,updated_at=now() where id=r.id returning * into r;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,org,'data_draft_discarded',r.id);
  return tw_identity.data_submission_projection(r);
 end if;
 v:=tw_identity.data_rule_for_applicant(org,grp);
 if r.rule_version<>v.version then raise exception 'Rules changed; draft cannot be submitted under old rules' using errcode='40001';end if;
 if p_command='save' then
  perform tw_identity.validate_data_values(v.metadata_fields,p_values,false);
  update tw_identity.data_submissions set metadata_values=p_values,revision=revision+1,updated_at=now() where id=r.id returning * into r;
 else
  perform tw_identity.validate_data_values(v.metadata_fields,r.metadata_values,true);
  perform tw_identity.data_repeat_check(org,grp,a,v.repeat_policy);
  update tw_identity.data_submissions set status='submitted',receipt_id=gen_random_uuid(),submitted_at=now(),updated_at=now(),revision=revision+1 where id=r.id returning * into r;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,org,'data_submission_received',r.id);
 end if;
 return tw_identity.data_submission_projection(r);
end $$;

revoke all on function tw_identity.require_data_intake(),tw_identity.publish_data_rules(uuid,uuid,integer,text),tw_identity.data_rule_for_applicant(uuid,uuid),tw_identity.data_form(uuid,uuid),tw_identity.validate_data_values(jsonb,jsonb,boolean),tw_identity.data_submission_projection(tw_identity.data_submissions),tw_identity.data_repeat_check(uuid,uuid,uuid,text),tw_identity.data_create_draft(uuid,uuid,integer,uuid),tw_identity.data_my_submission(uuid),tw_identity.data_my_list(),tw_identity.data_draft_command(uuid,integer,text,jsonb) from public,anon,authenticated;
grant execute on function tw_identity.publish_data_rules(uuid,uuid,integer,text),tw_identity.data_form(uuid,uuid),tw_identity.data_create_draft(uuid,uuid,integer,uuid),tw_identity.data_my_submission(uuid),tw_identity.data_my_list(),tw_identity.data_draft_command(uuid,integer,text,jsonb) to authenticated;
create function public.tw_d1_publish_rules(p_org uuid,p_group uuid,p_revision integer,p_repeat text) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.publish_data_rules(p_org,p_group,p_revision,p_repeat)$$;
create function public.tw_d1_data_form(p_org uuid,p_group uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_form(p_org,p_group)$$;
create function public.tw_d1_create_draft(p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_create_draft(p_org,p_group,p_version,p_key)$$;
create function public.tw_d1_my_submission(p_id uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_my_submission(p_id)$$;
create function public.tw_d1_my_list() returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_my_list()$$;
create function public.tw_d1_draft_command(p_id uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.data_draft_command(p_id,p_revision,p_command,p_values)$$;
revoke all on function public.tw_d1_publish_rules(uuid,uuid,integer,text),public.tw_d1_data_form(uuid,uuid),public.tw_d1_create_draft(uuid,uuid,integer,uuid),public.tw_d1_my_submission(uuid),public.tw_d1_my_list(),public.tw_d1_draft_command(uuid,integer,text,jsonb) from public,anon,authenticated;
grant execute on function public.tw_d1_publish_rules(uuid,uuid,integer,text),public.tw_d1_data_form(uuid,uuid),public.tw_d1_create_draft(uuid,uuid,integer,uuid),public.tw_d1_my_submission(uuid),public.tw_d1_my_list(),public.tw_d1_draft_command(uuid,integer,text,jsonb) to authenticated;

-- Restrict only the new D1 objects, including Supabase default privileges.
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.data_intake_gate,tw_identity.intake_rule_versions,tw_identity.data_submissions from service_role';
  execute 'revoke all on function tw_identity.require_data_intake(),tw_identity.publish_data_rules(uuid,uuid,integer,text),tw_identity.data_rule_for_applicant(uuid,uuid),tw_identity.data_form(uuid,uuid),tw_identity.validate_data_values(jsonb,jsonb,boolean),tw_identity.data_submission_projection(tw_identity.data_submissions),tw_identity.data_repeat_check(uuid,uuid,uuid,text),tw_identity.data_create_draft(uuid,uuid,integer,uuid),tw_identity.data_my_submission(uuid),tw_identity.data_my_list(),tw_identity.data_draft_command(uuid,integer,text,jsonb) from service_role';
  execute 'revoke all on function public.tw_d1_publish_rules(uuid,uuid,integer,text),public.tw_d1_data_form(uuid,uuid),public.tw_d1_create_draft(uuid,uuid,integer,uuid),public.tw_d1_my_submission(uuid),public.tw_d1_my_list(),public.tw_d1_draft_command(uuid,integer,text,jsonb) from service_role';
 end if;
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where ((n.nspname='public' and p.proname in ('tw_d1_publish_rules','tw_d1_data_form','tw_d1_create_draft','tw_d1_my_submission','tw_d1_my_list','tw_d1_draft_command')) or (n.nspname='tw_identity' and p.proname in ('require_data_intake','publish_data_rules','data_rule_for_applicant','data_form','validate_data_values','data_submission_projection','data_repeat_check','data_create_draft','data_my_submission','data_my_list','data_draft_command'))) and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('data_intake_gate','intake_rule_versions','data_submissions') and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D1 service role boundary failed';end if;
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('tw_d1_publish_rules','tw_d1_data_form','tw_d1_create_draft','tw_d1_my_submission','tw_d1_my_list','tw_d1_draft_command'))<>6
 or (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_data_intake','publish_data_rules','data_rule_for_applicant','data_form','validate_data_values','data_submission_projection','data_repeat_check','data_create_draft','data_my_submission','data_my_list','data_draft_command'))<>11
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('tw_d1_publish_rules','tw_d1_data_form','tw_d1_create_draft','tw_d1_my_submission','tw_d1_my_list','tw_d1_draft_command')
  and (p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or not has_function_privilege('authenticated',p.oid,'EXECUTE')))
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_data_intake','publish_data_rules','data_rule_for_applicant','data_form','validate_data_values','data_submission_projection','data_repeat_check','data_create_draft','data_my_submission','data_my_list','data_draft_command')
  and (p.prosecdef is distinct from (p.proname not in ('validate_data_values','data_submission_projection')) or has_function_privilege('anon',p.oid,'EXECUTE')
   or has_function_privilege('authenticated',p.oid,'EXECUTE') is distinct from (p.proname in ('publish_data_rules','data_form','data_create_draft','data_my_submission','data_my_list','data_draft_command'))))
 then raise exception 'D1 RPC boundary failed';end if;
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('data_intake_gate','intake_rule_versions','data_submissions'))<>3
 or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r'
  and (not c.relrowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
 then raise exception 'D1 private table boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled)
 then raise exception 'D1 gate must remain disabled';end if;
end $$;
commit;
