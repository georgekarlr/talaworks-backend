-- One transaction. Existing groups have no policy row and retain normal intake.
set local lock_timeout='5s';
set local statement_timeout='30s';

create table tw_identity.intake_policy_v1 (
 org_id uuid not null, group_id uuid not null,
 starts_at timestamptz, ends_at timestamptz, maximum integer,
 used integer not null default 0 check (used >= 0),
 primary key(org_id,group_id),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id) on delete cascade,
 check ((maximum is null and starts_at is not null and ends_at is not null and starts_at < ends_at)
     or (maximum is not null and maximum > 0 and starts_at is null and ends_at is null))
);
alter table tw_identity.intake_policy_v1 enable row level security;
revoke all on tw_identity.intake_policy_v1 from public,anon,authenticated,service_role;
create index intake_policy_end_v1 on tw_identity.intake_policy_v1(ends_at) where ends_at is not null;
create index intake_version_count_v1 on tw_identity.data_submissions(org_id,group_id,rule_version)
 where submitted_at is not null;

-- Only the server clock admits applicants. Active means explicitly enabled.
-- Pausing never arms a future automatic transition.
create function tw_identity.intake_allows_v1(p_org uuid,p_group uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select not exists(select 1 from tw_identity.intake_policy_v1 i
   where i.org_id=p_org and i.group_id=p_group and
   (i.used>=i.maximum or clock_timestamp()<i.starts_at or clock_timestamp()>=i.ends_at))
$$;

-- Preserve the exact identity, term and applicant checks. Abort on definition drift.
do $patch$
declare original text:=pg_get_functiondef('tw_identity.native_applicant_eligible(uuid,uuid)'::regprocedure);
 needle text:='g.status=''active''';
begin
 if (length(original)-length(replace(original,needle,'')))<>length(needle)
   or original like '%intake_allows_v1%' then raise exception 'Unexpected applicant guard'; end if;
 execute replace(original,needle,needle||' and tw_identity.intake_allows_v1(p_org,p_group)');
end $patch$;

-- Revision, role, scope and pause are enforced here even for direct RPC calls.
create function tw_identity.intake_policy_command_v1(p_input jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 a uuid:=tw_identity.actor();
 o uuid:=(p_input->>'organizationId')::uuid;
 g uuid:=(p_input->>'groupId')::uuid;
 writing boolean:=p_input->>'action'='save';
 summary jsonb; config jsonb; rev integer; current_version integer;
 policy tw_identity.intake_policy_v1%rowtype; received integer:=0;
begin
 if o is null or g is null or jsonb_typeof(p_input) is distinct from 'object'
   or coalesce(p_input->>'action','') not in ('read','save') or octet_length(p_input::text)>1024
   or p_input-array['action','organizationId','groupId','expectedRevision','policy']<>'{}'::jsonb
 then raise exception 'Invalid request' using errcode='22023'; end if;
 if writing then
  perform tw_identity.group_directory_lock(o,a);
  perform 1 from tw_identity.groups where org_id=o and id=g for update;
 end if;
 summary:=tw_identity.group_directory_summary(o,g,a);
 if coalesce(summary->>'myRole','') not in ('Owner','Manager') then
  raise exception 'Access denied' using errcode='42501'; end if;
 rev:=(summary->>'revision')::integer;
 select * into policy from tw_identity.intake_policy_v1 where org_id=o and group_id=g;
 if writing then
  if summary->>'status' is distinct from 'paused' or (p_input->>'expectedRevision')::int is distinct from rev
  then raise exception 'Refresh setup' using errcode='40001'; end if;
  config:=p_input->'policy';
  if jsonb_typeof(config) is distinct from 'object' then raise exception 'Invalid policy' using errcode='22023'; end if;
  if config='{"mode":"always"}'::jsonb then
   delete from tw_identity.intake_policy_v1 where org_id=o and group_id=g;
  else
   if config->>'mode'='scheduled' and config-array['mode','opens','closes']='{}'::jsonb
    and (config->>'opens') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$'
    and (config->>'closes') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$' then
    policy.starts_at:=((config->>'opens')::timestamp at time zone 'Asia/Manila');
    policy.ends_at:=((config->>'closes')::timestamp at time zone 'Asia/Manila');
    if policy.starts_at>=policy.ends_at or policy.ends_at<=clock_timestamp()
     or to_char(policy.starts_at at time zone 'Asia/Manila','YYYY-MM-DD"T"HH24:MI')<>config->>'opens'
     or to_char(policy.ends_at at time zone 'Asia/Manila','YYYY-MM-DD"T"HH24:MI')<>config->>'closes'
     then raise exception 'Invalid window' using errcode='22023'; end if;
    policy.maximum:=null;
   elsif config->>'mode'='limited' and config-array['mode','maximum']='{}'::jsonb
    and jsonb_typeof(config->'maximum')='number' and (config->>'maximum') ~ '^[1-9][0-9]{0,8}$' then
    policy.maximum:=(config->>'maximum')::integer;
    policy.starts_at:=null; policy.ends_at:=null;
   else raise exception 'Invalid policy' using errcode='22023'; end if;
   select max(version) into current_version from tw_identity.intake_rule_versions where org_id=o and group_id=g;
   select count(*) into received from tw_identity.data_submissions where org_id=o and group_id=g
    and rule_version=current_version and submitted_at is not null;
   insert into tw_identity.intake_policy_v1(org_id,group_id,starts_at,ends_at,maximum,used)
    values(o,g,policy.starts_at,policy.ends_at,policy.maximum,received)
    on conflict (org_id,group_id) do update set starts_at=excluded.starts_at,ends_at=excluded.ends_at,
      maximum=excluded.maximum,used=excluded.used;
  end if;
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision)
   values(a,o,'group_intake_policy',g,rev);
  select * into policy from tw_identity.intake_policy_v1 where org_id=o and group_id=g;
 end if;
 if policy.maximum is not null then
  config:=jsonb_build_object('mode','limited','maximum',policy.maximum);
 elsif policy.starts_at is not null then
  config:=jsonb_build_object('mode','scheduled',
   'opens',to_char(policy.starts_at at time zone 'Asia/Manila','YYYY-MM-DD"T"HH24:MI'),
   'closes',to_char(policy.ends_at at time zone 'Asia/Manila','YYYY-MM-DD"T"HH24:MI'));
 else config:=jsonb_build_object('mode','always'); end if;
 if policy.maximum is null and summary->>'status'='paused' then
  select count(*) into received from tw_identity.data_submissions where org_id=o and group_id=g
   and submitted_at is not null and rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=o and group_id=g);
 else received:=coalesce(policy.used,0); end if;
 return jsonb_build_object('organizationId',o,'groupId',g,'revision',rev,'policy',config,
   'received',received,'serverTime',floor(extract(epoch from clock_timestamp())*1000)::bigint);
end $$;
create function public.tw_intake_policy_v1(p_input jsonb) returns jsonb
 language sql set search_path='' as $$ select tw_identity.intake_policy_command_v1(p_input) $$;

-- Both open paths already lock the organization and group and verify publication.
create function tw_identity.intake_open_guard_v1() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if exists(select from tw_identity.intake_policy_v1 where org_id=new.org_id and group_id=new.id
   and (ends_at<=clock_timestamp() or used>=maximum)) then
  raise exception 'Window closed or limit reached' using errcode='40001'; end if;
 return new;
end $$;
create trigger check_intake_open_v1 before update of status on tw_identity.groups
 for each row when (new.status='active' and old.status is distinct from new.status)
 execute function tw_identity.intake_open_guard_v1();

create function tw_identity.intake_reset_v1() returns trigger
 language plpgsql security definer set search_path='' as $$
begin
 update tw_identity.intake_policy_v1 set used=0 where org_id=new.org_id and group_id=new.group_id;
 return new;
end $$;
create trigger reset_intake_count_v1 after insert on tw_identity.intake_rule_versions
 for each row execute function tw_identity.intake_reset_v1();

-- The two draft commands already serialize on the group. Claim the last slot
-- inside the receipt transaction. Retries, discards and staff decisions do not count.
create function tw_identity.intake_admit_v1() returns trigger
language plpgsql security definer set search_path='' as $$
declare policy tw_identity.intake_policy_v1%rowtype;
begin
 select * into policy from tw_identity.intake_policy_v1 where org_id=new.org_id and group_id=new.group_id for update;
 if not found then return new; end if;
 if policy.starts_at>clock_timestamp() or policy.ends_at<=clock_timestamp() or policy.used>=policy.maximum then
  raise exception 'Intake closed' using errcode='42501'; end if;
 if new.status='submitted' and policy.maximum is not null then
  update tw_identity.intake_policy_v1 set used=used+1 where org_id=new.org_id and group_id=new.group_id
   and used<maximum returning * into policy;
  if not found then raise exception 'No remaining places' using errcode='40001'; end if;
  if policy.used=policy.maximum then
   update tw_identity.groups set status='paused',revision=revision+1
    where org_id=new.org_id and id=new.group_id and status='active';
  end if;
 end if;
 return new;
end $$;
create trigger admit_new_draft_v1 before insert on tw_identity.data_submissions
 for each row when (new.status in ('draft','submitted')) execute function tw_identity.intake_admit_v1();
create trigger admit_draft_write_v1 before update on tw_identity.data_submissions
 for each row when (old.status='draft' and new.status in ('draft','submitted')) execute function tw_identity.intake_admit_v1();

-- Close the visible group status in batches. Expiry is enforced synchronously
-- even if the scheduler is offline. This job can never open a group.
create function tw_identity.close_scheduled_intake_v1() returns void
language sql security definer set search_path='' as $$
 with due as (
  select g.id,g.org_id from tw_identity.intake_policy_v1 i
  join tw_identity.groups g on g.id=i.group_id and g.org_id=i.org_id
  where g.status='active' and i.ends_at<=statement_timestamp()
  order by i.ends_at limit 500 for update of g skip locked
 )
 update tw_identity.groups g set status='paused',revision=revision+1 from due d
  where g.org_id=d.org_id and g.id=d.id and g.status='active'
$$;

revoke all on function tw_identity.intake_allows_v1(uuid,uuid),tw_identity.intake_admit_v1(),
 tw_identity.intake_reset_v1(),tw_identity.intake_open_guard_v1(),tw_identity.close_scheduled_intake_v1(),
 tw_identity.intake_policy_command_v1(jsonb),public.tw_intake_policy_v1(jsonb)
 from public,anon,authenticated,service_role;
grant execute on function tw_identity.intake_policy_command_v1(jsonb),public.tw_intake_policy_v1(jsonb) to authenticated;
select cron.schedule('talaworks-close-scheduled-intake-v1','* * * * *','select tw_identity.close_scheduled_intake_v1()');
notify pgrst,'reload schema';
