-- Install in one transaction after submission-workspace.sql, group-analytics.sql
-- and appointments.sql, before deploying the Worker and the new queue client.
-- No changes to data, grants or endpoint names.
set local lock_timeout='4s';

-- An expected actor is a precondition only. Always authorize using the
-- authenticated actor and the existing organization, seat and stage checks.
-- Older clients omit it and receive the original response shape.
do $$
declare
 src text:=pg_get_functiondef('tw_identity.group_dashboard_v1(jsonb)'::regprocedure);
 check_point constant text:='perform tw_identity.require_data_processing();';
 read_point constant text:='return tw_identity.queue_page_v1(o,g,a,info,p_input);';
begin
 if cardinality(string_to_array(src,check_point)) is distinct from 2
    or cardinality(string_to_array(src,read_point)) is distinct from 2
    or strpos(src,'expectedActor')>0 then
  raise exception 'Unexpected dashboard session dependency';
 end if;
 src:=replace(src,check_point,check_point||$guard$
 if cmd in ('queue','assign') and p_input ? 'expectedActor'
    and (a is null or p_input->'expectedActor' is distinct from to_jsonb(a)) then
  raise exception 'Session changed' using errcode='42501';
 end if;$guard$);
 src:=replace(src,read_point,$read$
  result:=tw_identity.queue_page_v1(o,g,a,info,p_input);
  if p_input ? 'expectedActor' then
   result:=result||jsonb_build_object('self',a);
  end if;
  return result;$read$);
 execute src;
end $$;
