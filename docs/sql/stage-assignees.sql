-- Apply after stage-routing.sql. Group-defined receipt names are deliberately
-- independent of auth email, citizen profiles and internal account metadata.
set local lock_timeout='4s';
create table tw_identity.staff_names_v1(
 org_id uuid not null,group_id uuid not null,staff uuid not null,
 label text not null check(length(label) between 1 and 60 and label ~ '^[[:alpha:]][[:alpha:] .’''-]*$'),
 primary key(org_id,group_id,staff),foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create unique index staff_names_distinct_v1 on tw_identity.staff_names_v1(org_id,group_id,lower(label));
alter table tw_identity.staff_names_v1 enable row level security;
revoke all on tw_identity.staff_names_v1 from public,anon,authenticated,service_role;

create function tw_identity.staff_label_v1(o uuid,g uuid,who uuid) returns text
 language sql stable strict set search_path='' as $$
 select coalesce((select coalesce(n.label,k.preset::text||' · '||upper(left(md5(g::text||who::text),6)))
  from tw_identity.group_grants k left join tw_identity.staff_names_v1 n on n.org_id=o and n.group_id=g and n.staff=who
  where k.org_id=o and k.group_id=g and k.principal_id=who),'Staff · '||upper(left(md5(g::text||who::text),6)))
$$;

create function tw_identity.receipt_assignment_v1(s tw_identity.data_submissions,viewer uuid,personal boolean,workflow text)
 returns jsonb language plpgsql stable set search_path='' as $$
declare person uuid;backup_id uuid;
begin
 if s.status is distinct from 'submitted' then return null;end if;
 select j.handler into person from tw_identity.group_assignments_v1 j
  where j.org_id=s.org_id and j.group_id=s.group_id and j.submission_id=s.id;
 if person is null then
  return jsonb_build_object('kind',case when tw_identity.outcome_for_v1(s)->>'role'='information' then 'information' else 'unassigned' end);
 end if;
 if coalesce(workflow,'received') in ('received','in_review')
  and not exists(select from tw_identity.data_submissions x where x.replaces_id=s.id and x.status='submitted') then
  select d.backup into backup_id from tw_identity.active_cover_v1(s,person) d;
 end if;
 return jsonb_strip_nulls(jsonb_build_object('kind','assigned',
  'name',tw_identity.staff_label_v1(s.org_id,s.group_id,person),
  'cover',tw_identity.staff_label_v1(s.org_id,s.group_id,backup_id),
  'mine',case when not personal and person=viewer then true end,
  'coverMine',case when not personal and backup_id=viewer then true end));
end $$;

create function tw_identity.save_staff_name_v1(o uuid,g uuid,p jsonb)
 returns void language plpgsql set search_path='' as $$
declare who uuid:=(p->>'staff')::uuid;value text:=btrim(p->>'publicName');
begin
 if who is null or not tw_identity.routing_member_v1(o,g,who)
  or jsonb_typeof(p->'publicName') is distinct from 'string'
  or p ?| array['enabled','roster','stage','members']
  or length(value)>60 or (value<>'' and value !~ '^[[:alpha:]][[:alpha:] .’''-]*$')
 then raise exception 'Invalid public staff name' using errcode='22023';end if;
 if value='' then
  delete from tw_identity.staff_names_v1 where org_id=o and group_id=g and staff=who;
 else
  insert into tw_identity.staff_names_v1 values(o,g,who,value)
   on conflict(org_id,group_id,staff) do update set label=excluded.label;
 end if;
end $$;
revoke all on function tw_identity.staff_label_v1(uuid,uuid,uuid),
 tw_identity.receipt_assignment_v1(tw_identity.data_submissions,uuid,boolean,text),
 tw_identity.save_staff_name_v1(uuid,uuid,jsonb) from public,anon,authenticated,service_role;

create function pg_temp.staff_name_patch(n text,needle text,replacement text) returns void language plpgsql as $$
declare original text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if array_length(string_to_array(original,needle),1) is distinct from 2 then raise exception 'Unexpected staff name dependency %',n;end if;
 execute replace(original,needle,replacement);
end $$;
select pg_temp.staff_name_patch('database_quota_scope_v1',$a$'stage_routing_v1'$a$,$b$'staff_names_v1','stage_routing_v1'$b$);
select pg_temp.staff_name_patch('account_database_quota_v1',$a$'stage_routing_v1'$a$,$b$'staff_names_v1','stage_routing_v1'$b$);
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.staff_names_v1
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.staff_names_v1
 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();

-- The parent dashboard checks management permission, confirmation, revision and group lock.
select pg_temp.staff_name_patch('routing_settings_v1',$a$if p->>'action'='routing' and (p ? 'stage'$a$,$b$if p->>'action'='routing' and p ? 'publicName' then
  perform tw_identity.save_staff_name_v1(o,g,p);
 elsif p->>'action'='routing' and (p ? 'stage'$b$);
select pg_temp.staff_name_patch('queue_page_v1',$a$'today',tw_identity.work_date_v1(),$a$,$b$'today',tw_identity.work_date_v1(),
   'staffNames',coalesce((select jsonb_agg(jsonb_build_object('id',k.principal_id,'display',tw_identity.staff_label_v1(o,g,k.principal_id),'custom',n.label))
    from tw_identity.group_grants k left join tw_identity.staff_names_v1 n on n.org_id=o and n.group_id=g and n.staff=k.principal_id
    where k.org_id=o and k.group_id=g and k.preset<>'Viewer'),'[]'),$b$);

-- Preserve the existing attempt window, audience and restricted-entry checks.
do $$begin
 if exists(select from pg_proc where pronamespace='tw_identity'::regnamespace and proname='application_timeline_v1'
  and md5(prosrc)<>'5dcab0e19fafed76bf7ccfd272e9a7e8') then raise exception 'Review changed timeline first';end if;
end $$;
CREATE OR REPLACE FUNCTION tw_identity.application_timeline_v1(root tw_identity.data_submissions, viewer uuid, personal boolean)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 with recursive family(id) as (
  select root.id where viewer=tw_identity.actor() and (not personal or viewer=root.applicant_id)
  union
  select n.id from family b
  join tw_identity.data_submissions current_row on current_row.id=b.id
  cross join lateral (
   select source_id other from tw_identity.stage_visits_v1 where child_id=b.id
   union all select child_id from tw_identity.stage_visits_v1 where source_id=b.id
   union all select source_id from tw_identity.connected_visits_v1 where personal and child_id=b.id
   union all select child_id from tw_identity.connected_visits_v1 where personal and source_id=b.id
   union all select current_row.retry_of
   union all select current_row.replaces_id
   union all select x.id from tw_identity.data_submissions x where x.retry_of=b.id and x.status in ('draft','submitted')
   union all select x.id from tw_identity.data_submissions x where x.replaces_id=b.id and x.status in ('draft','submitted')
  ) k join tw_identity.data_submissions n on n.id=k.other and n.org_id=root.org_id
    and n.applicant_id=root.applicant_id and (personal or n.group_id=root.group_id)
    and (n.status='submitted' or (personal and n.status='draft'))
 ), scoped as materialized (
  select s.id,s.created_at,
   case when personal then 1 else coalesce(tw_identity.stage_access_v1(s,viewer),0) end permission,
   case when s.replaces_id is not null then 'revision'
    when s.retry_of is null then 'stage'
    when s.interactive_state ? 'entry' then 'retry' else 'restart' end kind
  from family b join tw_identity.data_submissions s on s.id=b.id
 ), sequenced as (
  select *,1+count(*) filter(where kind='restart') over w as run,
   count(*) filter(where kind in ('stage','restart')) over w as step
  from scoped window w as (order by created_at,id)
 ), numbered as (
  select *,dense_rank() over(partition by run order by step) as stage,
   row_number() over(partition by step order by created_at,id) as attempt,
   row_number() over(order by created_at,id) as pos,
   count(*) over() as total
  from sequenced
 ), windowed as materialized (
  select n.* from numbered n cross join (select pos from numbered where id=root.id) center_row
  where abs(n.pos-center_row.pos)<=10
 ), items as (
  select b.pos,b.total,case when b.permission=0 then jsonb_build_object('access','none') else
   jsonb_strip_nulls(jsonb_build_object(
    'access',case when b.permission=1 then 'read' else 'process' end,
    'id',s.id,'receipt',s.receipt_id,'group',g.name,'version',s.rule_version,
    'application',b.run,'stage',b.stage,'attempt',b.attempt,'kind',b.kind,
    'assignment',case when s.status='submitted' then tw_identity.receipt_assignment_v1(s,viewer,personal,w.state) end,
    'title',coalesce(f->>'title',g.name),'time',coalesce(s.submitted_at,s.created_at),
    'state',case when s.status='draft' then 'draft'
     when w.decision is not null then w.decision
     when exists(select from tw_identity.data_submissions x where x.replaces_id=s.id and x.status='submitted') then 'replaced'
     when tw_identity.awaiting_update_v1(s) then 'update_required'
     when s.interactive_state ? 'request' then 'needs_corrections'
     when w.state='in_review' and jsonb_array_length(coalesce(s.interactive_state->'history','[]'))>0 then 'resubmitted'
     else coalesce(w.state,'received') end,
    'events',coalesce((
     select jsonb_agg(jsonb_build_object('state',e.kind,'time',e.at_time) order by e.at_time,e.seq)
      from (
       select * from (
        select c.state kind,c.created_at at_time,c.revision::bigint seq from tw_identity.data_case_events c where c.submission_id=b.id
        union all
        select m.audience,m.sent_at,m.id from tw_identity.case_messages_v1 m where m.submission_id=b.id
         and m.org_id=root.org_id and m.audience in ('correction','corrected')
       ) events where at_time is not null order by at_time desc,seq desc limit 12
      ) e
    ),'[]')
   )) end as item
  from windowed b join tw_identity.data_submissions s on s.id=b.id
  join tw_identity.groups g on g.org_id=s.org_id and g.id=s.group_id
  left join tw_identity.data_case_workflow w on w.submission_id=s.id
  left join tw_identity.intake_rule_versions v on v.org_id=s.org_id and v.group_id=s.group_id and v.version=s.rule_version
  left join lateral jsonb_array_elements(v.interactive_definition->'forms') f on f->>'id'=s.interactive_state->'path'->>-1
 )
 select jsonb_build_object('items',jsonb_agg(item order by pos),'earlier',min(pos)>1,'later',max(pos)<max(total)) from items
$function$;
revoke all on function tw_identity.application_timeline_v1(tw_identity.data_submissions,uuid,boolean) from public,anon,authenticated,service_role;
