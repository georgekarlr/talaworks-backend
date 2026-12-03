-- Private D3 advanced condition primitives. No publication, admission,
-- submission or transition wiring yet; no operational grants.
begin;
create function tw_identity.workflow_condition_nodes(p_rule jsonb,p_form jsonb,p_before bigint,p_depth integer,p_budget integer) returns integer
language plpgsql immutable set search_path='' as $$
declare k text;f jsonb;child jsonb;n integer:=1;op text;v jsonb;
begin
 if p_depth is null or p_depth>8 or p_depth<0 or p_budget is null or p_budget<1 then raise exception 'Condition complexity exceeded' using errcode='22023';end if;
 k:=p_rule->>'kind';
 if k in ('all','any') then
  if not tw_identity.workflow_exact_keys(p_rule,array['kind','rules']) or jsonb_typeof(p_rule->'rules') is distinct from 'array' then raise exception 'Invalid condition group' using errcode='22023';end if;
  if jsonb_array_length(p_rule->'rules') not between 2 and 32 then raise exception 'Invalid condition group' using errcode='22023';end if;
  for child in select value from jsonb_array_elements(p_rule->'rules') loop
   n:=n+tw_identity.workflow_condition_nodes(child,p_form,p_before,p_depth+1,p_budget-n);
  end loop;
  return n;
 end if;
 if k is distinct from 'compare' or not tw_identity.workflow_exact_keys(p_rule,array['fieldId','kind','op','value'])
 or not tw_identity.workflow_uuid(p_rule->'fieldId') or jsonb_typeof(p_rule->'op') is distinct from 'string' then raise exception 'Invalid condition comparison' using errcode='22023';end if;
 select e.value into f from jsonb_array_elements(p_form->'fields') with ordinality e(value,pos) where e.pos<p_before and e.value->'id'=p_rule->'fieldId';
 if not found then raise exception 'Invalid condition field order' using errcode='22023';end if;
 op:=p_rule->>'op';v:=p_rule->'value';k:=f->>'type';
 if k='number' then
  if jsonb_typeof(v) is distinct from 'number' or op not in ('eq','ne','lt','lte','gt','gte') then raise exception 'Invalid numeric condition' using errcode='22023';end if;
  if abs((v#>>'{}')::numeric)>1000000000000 then raise exception 'Numeric condition outside supported range' using errcode='22023';end if;
 elsif k in ('select','checkboxes') then
  if not tw_identity.workflow_uuid(v) or not exists(select 1 from jsonb_array_elements(f->'options') o where o.value->'id'=v)
   or (k='select' and op not in ('eq','ne')) or (k='checkboxes' and op not in ('contains','not_contains')) then raise exception 'Invalid option condition' using errcode='22023';end if;
 else raise exception 'Unsupported condition field' using errcode='22023';end if;
 return n;
end $$;

create function tw_identity.workflow_validate_conditions(p_form jsonb,p_config jsonb,p_routes jsonb) returns void
language plpgsql set search_path='' as $$
declare q jsonb;f jsonb;pos bigint;before_pos bigint;budget integer:=256;field_ids text[]:='{}';route_ids text[]:='{}';used text[]:='{}';k text;
begin
 perform tw_identity.workflow_validate_form(p_form);
 if not tw_identity.workflow_exact_keys(p_config,array['fallbackRouteIds','routes','visibility']) or octet_length(p_config::text)>262144
 or jsonb_typeof(p_config->'fallbackRouteIds') is distinct from 'array' or jsonb_typeof(p_config->'routes') is distinct from 'array'
 or jsonb_typeof(p_config->'visibility') is distinct from 'array' or jsonb_typeof(p_routes) is distinct from 'array' then raise exception 'Invalid condition configuration' using errcode='22023';end if;
 before_pos:=jsonb_array_length(p_form->'fields')+1;
 for q in select value from jsonb_array_elements(p_routes) loop
  k:=q#>>'{}';
  if not tw_identity.workflow_uuid(q) or k=any(route_ids) then raise exception 'Invalid route IDs' using errcode='22023';end if;
  route_ids:=array_append(route_ids,k);
 end loop;
 if jsonb_array_length(p_config->'visibility')>=before_pos or jsonb_array_length(p_config->'routes')>cardinality(route_ids)
 or jsonb_array_length(p_config->'fallbackRouteIds')>cardinality(route_ids) then raise exception 'Invalid condition coverage' using errcode='22023';end if;
 for q in select value from jsonb_array_elements(p_config->'visibility') loop
  if not tw_identity.workflow_exact_keys(q,array['fieldId','when']) or not tw_identity.workflow_uuid(q->'fieldId') then raise exception 'Invalid visibility rule' using errcode='22023';end if;
  k:=q->>'fieldId';
  select e.pos into pos from jsonb_array_elements(p_form->'fields') with ordinality e(value,pos) where e.value->>'id'=k;
  if not found or k=any(field_ids) then raise exception 'Invalid visibility target' using errcode='22023';end if;
  field_ids:=array_append(field_ids,k);
  budget:=budget-tw_identity.workflow_condition_nodes(q->'when',p_form,pos,0,budget);
 end loop;
 for q in select value from jsonb_array_elements(p_config->'routes') loop
  if not tw_identity.workflow_exact_keys(q,array['routeId','when']) or not tw_identity.workflow_uuid(q->'routeId') then raise exception 'Invalid route rule' using errcode='22023';end if;
  k:=q->>'routeId';
  if not k=any(route_ids) or k=any(used) then raise exception 'Invalid route rule coverage' using errcode='22023';end if;
  used:=array_append(used,k);
  budget:=budget-tw_identity.workflow_condition_nodes(q->'when',p_form,before_pos,0,budget);
 end loop;
 for q in select value from jsonb_array_elements(p_config->'fallbackRouteIds') loop
  k:=q#>>'{}';
  if not tw_identity.workflow_uuid(q) or not k=any(route_ids) or k=any(used) then raise exception 'Invalid fallback route' using errcode='22023';end if;
  used:=array_append(used,k);
 end loop;
 if cardinality(used)<>cardinality(route_ids) then raise exception 'Unmapped route' using errcode='22023';end if;
end $$;

-- Internal evaluator: call only with a validated tree and typed answers.
-- SQL NULL represents unknown. Missing or hidden values cannot satisfy ne.
create function tw_identity.workflow_condition_truth(p_rule jsonb,p_answers jsonb) returns boolean
language plpgsql immutable set search_path='' as $$
declare k text:=p_rule->>'kind';op text:=p_rule->>'op';x jsonb;v jsonb:=p_rule->'value';child jsonb;result boolean;t boolean;
begin
 if k in ('all','any') then
  result:=k='all';
  for child in select value from jsonb_array_elements(p_rule->'rules') loop
   t:=tw_identity.workflow_condition_truth(child,p_answers);
   if k='all' then result:=result and t;else result:=result or t;end if;
  end loop;
  return result;
 end if;
 if k is distinct from 'compare' then raise exception 'Invalid condition' using errcode='22023';end if;
 x:=p_answers->(p_rule->>'fieldId');
 if x is null or x='null'::jsonb then return null;end if;
 -- Compare numbers in the JS double domain rather than arbitrary-precision
 -- JSON numeric equality. Out-of-range conversion fails closed.
 if jsonb_typeof(v)='number' then
  if jsonb_typeof(x) is distinct from 'number' then raise exception 'Invalid numeric operand' using errcode='22023';end if;
  case op
   when 'eq' then return (x#>>'{}')::double precision=(v#>>'{}')::double precision;
   when 'ne' then return (x#>>'{}')::double precision<>(v#>>'{}')::double precision;
   when 'lt' then return (x#>>'{}')::double precision<(v#>>'{}')::double precision;
   when 'lte' then return (x#>>'{}')::double precision<=(v#>>'{}')::double precision;
   when 'gt' then return (x#>>'{}')::double precision>(v#>>'{}')::double precision;
   when 'gte' then return (x#>>'{}')::double precision>=(v#>>'{}')::double precision;
   else raise exception 'Invalid numeric operator' using errcode='22023';
  end case;
 end if;
 if op in ('eq','ne') and jsonb_typeof(x)='string' and jsonb_typeof(v)='string' then
  if op='eq' then return x=v;else return x<>v;end if;
 elsif op in ('contains','not_contains') and jsonb_typeof(x)='array' and jsonb_typeof(v)='string' then
  t:=x @> jsonb_build_array(v);if op='contains' then return t;else return not t;end if;
 end if;
 raise exception 'Invalid condition operand' using errcode='22023';
end $$;

create function tw_identity.workflow_condition_projection(p_form jsonb,p_config jsonb,p_routes jsonb,p_answers jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare f jsonb;q jsonb;k text;fields jsonb:='[]';visible jsonb:='[]';hidden jsonb:='[]';effective jsonb:='{}';
begin
 perform tw_identity.workflow_validate_conditions(p_form,p_config,p_routes);
 perform tw_identity.workflow_validate_answers(p_form,p_answers,false);
 for f in select e.value from jsonb_array_elements(p_form->'fields') with ordinality e(value,pos) order by e.pos loop
  k:=f->>'id';
  select r.value into q from jsonb_array_elements(p_config->'visibility') r where r.value->>'fieldId'=k;
  if found and tw_identity.workflow_condition_truth(q->'when',effective) is distinct from true then
   hidden:=hidden||jsonb_build_array(k);
  else
   visible:=visible||jsonb_build_array(k);fields:=fields||jsonb_build_array(f);
   if p_answers ? k then effective:=effective||jsonb_build_object(k,p_answers->k);end if;
  end if;
 end loop;
 return jsonb_build_object('form',jsonb_set(p_form,array['fields'],fields),'answers',effective,'visibleFieldIds',visible,'hiddenFieldIds',hidden);
end $$;

-- Metadata-only guard. Until canonical attachment ownership is integrated,
-- every attachment-bearing original form remains draft-only (even if hidden).
-- This deliberate restriction prevents an early storage-policy bypass.
create function tw_identity.workflow_validate_conditional_answers(p_form jsonb,p_config jsonb,p_routes jsonb,p_answers jsonb,p_complete boolean) returns jsonb
language plpgsql set search_path='' as $$
declare p jsonb;
begin
 if p_complete is null then raise exception 'Invalid completion flag' using errcode='22023';end if;
 p:=tw_identity.workflow_condition_projection(p_form,p_config,p_routes,p_answers);
 if p->'answers' is distinct from p_answers then raise exception 'Hidden answers must be cleared' using errcode='22023';end if;
 if p_complete and exists(select 1 from jsonb_array_elements(p_form->'fields') f where f.value->>'type'='attachment') then raise exception 'Verified attachment integration unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_validate_answers(p->'form',p->'answers',p_complete);
 return p-'form';
end $$;

-- Caller must use immutable accepted answers under canonical scope locks.
-- Not a transition or permission check; returns IDs in publication order.
create function tw_identity.workflow_conditional_routes(p_form jsonb,p_config jsonb,p_routes jsonb,p_answers jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare p jsonb;q jsonb;r jsonb;t boolean;unknown_present boolean:=false;matched jsonb:='[]';result jsonb:='[]';
begin
 p:=tw_identity.workflow_condition_projection(p_form,p_config,p_routes,p_answers);
 if p->'answers' is distinct from p_answers then raise exception 'Hidden answers must be cleared' using errcode='22023';end if;
 for q in select value from jsonb_array_elements(p_config->'routes') loop
  t:=tw_identity.workflow_condition_truth(q->'when',p->'answers');
  if t is true then matched:=matched||jsonb_build_array(q->'routeId');
  elsif t is null then unknown_present:=true;end if;
 end loop;
 if jsonb_array_length(matched)=0 and not unknown_present then matched:=p_config->'fallbackRouteIds';end if;
 for r in select e.value from jsonb_array_elements(p_routes) with ordinality e(value,pos) order by e.pos loop
  if matched @> jsonb_build_array(r) then result:=result||jsonb_build_array(r);end if;
 end loop;
 return result;
end $$;

revoke all on function tw_identity.workflow_condition_nodes(jsonb,jsonb,bigint,integer,integer),
 tw_identity.workflow_validate_conditions(jsonb,jsonb,jsonb),tw_identity.workflow_condition_truth(jsonb,jsonb),
 tw_identity.workflow_condition_projection(jsonb,jsonb,jsonb,jsonb),tw_identity.workflow_validate_conditional_answers(jsonb,jsonb,jsonb,jsonb,boolean),
 tw_identity.workflow_conditional_routes(jsonb,jsonb,jsonb,jsonb)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
