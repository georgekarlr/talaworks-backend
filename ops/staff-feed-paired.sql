-- Paired timings of the installed staff feed and its original SQL query.
-- Requires one explicitly authorized QA group with a seated Viewer and a synthetic case.
-- The migration role needs temporary-function privileges. No permanent writes or row values returned.
begin;
set local statement_timeout='10s';
create temp table measurements(iter int,variant text,elapsed numeric,notices int) on commit drop;

do $control$
declare fn regprocedure:='tw_identity.scoped_notice_feed_v1(uuid,text,uuid)'::regprocedure; src text; core text;
begin
 select prosrc into strict src from pg_proc where oid=fn and provolatile='s' and not prosecdef;
 if md5(src)<>'480e38b855e44972a1bb6e90c1635349' then raise exception 'Review deployed feed before benchmarking';end if;
 core:=split_part(split_part(src,E' return query\n',2),E';\nend\n',1);
 if md5(core)<>'2f55b405f84f9ab48a8301bfc01a2325' then raise exception 'Original query changed';end if;
 execute format('create function pg_temp.prior_feed(a uuid,p_scope text,p_org uuid) returns %s language sql stable set search_path to '''' as %L',pg_get_function_result(fn),core);
end $control$;

do $bench$
declare who uuid; org uuid; start_at timestamptz; baseline jsonb; deployed jsonb; use_new boolean;
begin
 select q.viewer,q.oid into strict who,org from (
  select o.id as oid,k.principal_id as viewer
  from tw_identity.organizations o join tw_identity.groups g on g.org_id=o.id and g.owner_id=o.owner_id
  join tw_identity.group_grants k on k.org_id=o.id and k.group_id=g.id and k.preset='Viewer'
  where o.name='TalaWorks Staff QA' and g.name='Staff Access QA' and o.status='active' and g.status='paused'
 ) q;
 if not tw_identity.member_of(org,who) then raise exception 'Fixture Viewer must be seated';end if;
 -- Warm twice. Alternate the first query to limit order effects.
 for k in 1..13 loop
  for pos in 0..1 loop
   use_new:=(k+pos)%2=0;
   start_at:=clock_timestamp();
   if use_new then
    select coalesce(jsonb_agg(to_jsonb(f) order by f.key_id),'[]'::jsonb) into deployed
    from tw_identity.scoped_notice_feed_v1(who,'staff',org) f;
   else
    select coalesce(jsonb_agg(to_jsonb(f) order by f.key_id),'[]'::jsonb) into baseline
    from pg_temp.prior_feed(who,'staff',org) f;
   end if;
   insert into measurements values(k,case when use_new then 'deployed' else 'prior' end,
    extract(epoch from clock_timestamp()-start_at)*1000,jsonb_array_length(case when use_new then deployed else baseline end));
  end loop;
  if baseline is distinct from deployed or jsonb_array_length(deployed)<>1 then raise exception 'Feed changed or expected fixture notice missing';end if;
 end loop;
end $bench$;
select variant,count(*) as runs,max(notices) as notices,
 round((percentile_cont(.5) within group(order by elapsed))::numeric,3) as median_ms,round(max(elapsed),3) as max_ms
from measurements where iter>2 group by variant order by variant;
rollback;
