-- Apply after staff workload and appointments, in one transaction.
set local lock_timeout='4s';

-- Stable stage identities follow a publication revision. No row means the
-- ordinary group pool. A configured team never falls back to unrelated staff.
create table tw_identity.stage_routing_v1(
 org_id uuid not null,group_id uuid not null,stage_id uuid not null,
 members uuid[] not null check(cardinality(members) between 1 and 200),
 configured_by uuid not null,
 primary key(org_id,group_id,stage_id),
 foreign key(org_id,group_id) references tw_identity.group_routing_v1(org_id,group_id)
);
alter table tw_identity.stage_routing_v1 enable row level security;
revoke all on tw_identity.stage_routing_v1 from public,anon,authenticated,service_role;

create function tw_identity.routing_stages_v1(o uuid,g uuid,v int)
 returns table(stage_id uuid,label text,position_no bigint,mode text)
 language sql stable set search_path='' as $$
 with forms as (
  select (f->>'stage')::uuid k,f->>'title' title,idx,
   (f->'outcome'->>'checkpoint'='true' or f->>'fallback'='review' or
    exists(select from jsonb_array_elements(f->'rules') r where r->>'to'='review')) as endpoint,
   coalesce(f->'outcome'->>'role','standard')<>'information' as reviewed
  from tw_identity.intake_rule_versions d,
   lateral jsonb_array_elements(d.interactive_definition->'forms') with ordinality x(f,idx)
  where d.org_id=o and d.group_id=g and d.version=v
 )
 select k,string_agg(title,' / ' order by idx),min(idx),
  case when bool_or(endpoint and reviewed) then 'review' when bool_or(endpoint) then 'information' else 'continue' end
 from forms where k is not null group by k
$$;

create function tw_identity.stage_routing_save_v1(o uuid,g uuid,a uuid,p jsonb)
 returns void language plpgsql set search_path='' as $$
declare k uuid:=(p->>'stage')::uuid;v int:=(p->>'version')::int;team uuid[];pool jsonb;
begin
 if v is null or v is distinct from (select max(version) from tw_identity.intake_rule_versions where org_id=o and group_id=g)
  or not exists(select from tw_identity.routing_stages_v1(o,g,v) t where t.stage_id=k and t.mode='review')
  then raise exception 'Refresh published stages' using errcode='40001';end if;
 if p ? 'roster' or p ? 'enabled' or not p ? 'members' then raise exception 'Invalid stage configuration' using errcode='22023';end if;
 if p->'members'='null' then
  delete from tw_identity.stage_routing_v1 where org_id=o and group_id=g and stage_id=k;
  return;
 end if;
 select roster into pool from tw_identity.group_routing_v1 where org_id=o and group_id=g;
 if pool is null or jsonb_typeof(p->'members') is distinct from 'array' or jsonb_array_length(p->'members') not between 1 and 200
 then raise exception 'Choose staff from the pool' using errcode='22023';end if;
 select array_agg(distinct x::uuid order by x::uuid) into team from jsonb_array_elements_text(p->'members') f(x);
 if cardinality(team)<>jsonb_array_length(p->'members') or exists(
  select from unnest(team) m(id) where m.id is null or not tw_identity.routing_member_v1(o,g,m.id)
   or not exists(select from jsonb_array_elements(pool) x where (x->>'id')::uuid=m.id)
   or exists(select from tw_identity.stage_limits_v1 l where l.org_id=o and l.group_id=g and l.stage_id=k and l.principal_id=m.id)
 ) then raise exception 'Check staff and stage permissions' using errcode='22023';end if;
 insert into tw_identity.stage_routing_v1 values(o,g,k,team,a)
 on conflict(org_id,group_id,stage_id) do update set members=excluded.members,configured_by=excluded.configured_by;
end $$;

-- Resolve the last submitted form against this receipt's own version.
-- Both automatic assignment and balance proposals use the same filtered pool.
create function tw_identity.stage_pool_v1(s tw_identity.data_submissions,pool jsonb)
 returns jsonb language sql stable set search_path='' as $$
 with chosen as (
  select t.members from tw_identity.intake_rule_versions v
   cross join lateral jsonb_array_elements(v.interactive_definition->'forms') f
   join tw_identity.stage_routing_v1 t on t.org_id=s.org_id and t.group_id=s.group_id and t.stage_id=(f->>'stage')::uuid
  where v.org_id=s.org_id and v.group_id=s.group_id and v.version=s.rule_version
   and f->>'id'=s.interactive_state->'path'->>-1
 )
 select coalesce((select coalesce((select jsonb_agg(x) from jsonb_array_elements(pool) x
   where (x->>'id')::uuid=any(c.members)),'[]'::jsonb) from chosen c),pool)
$$;
revoke all on function tw_identity.routing_stages_v1(uuid,uuid,int),
 tw_identity.stage_routing_save_v1(uuid,uuid,uuid,jsonb),
 tw_identity.stage_pool_v1(tw_identity.data_submissions,jsonb) from public,anon,authenticated,service_role;

-- Keep the existing group lock, revision check, audit event and manager gate.
create function pg_temp.stage_routing_patch(n text,needle text,replacement text) returns void language plpgsql as $$
declare original text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if array_length(string_to_array(original,needle),1) is distinct from 2 then raise exception 'Unexpected stage routing dependency %',n;end if;
 execute replace(original,needle,replacement);
end $$;
select pg_temp.stage_routing_patch('database_quota_scope_v1',$a$'group_routing_v1'$a$,$b$'stage_routing_v1','group_routing_v1'$b$);
select pg_temp.stage_routing_patch('account_database_quota_v1',$a$'group_routing_v1'$a$,$b$'stage_routing_v1','group_routing_v1'$b$);
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.stage_routing_v1
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.stage_routing_v1
 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();

select pg_temp.stage_routing_patch('routing_settings_v1',$a$if p->>'action'='routing' then$a$,$b$if p->>'action'='routing' and (p ? 'stage' or p ? 'members') then
  perform tw_identity.stage_routing_save_v1(o,g,a,p);
 elsif p->>'action'='routing' then$b$);
select pg_temp.stage_routing_patch('queue_page_v1',$a$'today',tw_identity.work_date_v1(),$a$,$b$'today',tw_identity.work_date_v1(),
   'stages',coalesce((select jsonb_agg(jsonb_build_object(
    'key',t.stage_id,'label',t.label,'mode',t.mode,'members',r.members,
    'restricted',coalesce((select jsonb_agg(l.principal_id) from tw_identity.stage_limits_v1 l
       where l.org_id=o and l.group_id=g and l.stage_id=t.stage_id),'[]'))
    order by t.position_no) from tw_identity.routing_stages_v1(o,g,ver) t
    left join tw_identity.stage_routing_v1 r on r.org_id=o and r.group_id=g and r.stage_id=t.stage_id),'[]'),$b$);
select pg_temp.stage_routing_patch('route_to_v1',$a$with available as materialized ($a$,$b$with pool as materialized (
  select tw_identity.stage_pool_v1(s,roster_data) members
 ), available as materialized ($b$);
select pg_temp.stage_routing_patch('route_to_v1',$a$jsonb_to_recordset(roster_data) x$a$,$b$jsonb_to_recordset((select members from pool)) x$b$);
select pg_temp.stage_routing_patch('route_to_v1',$a$jsonb_to_recordset(roster_data) old$a$,$b$jsonb_to_recordset((select members from pool)) old$b$);
