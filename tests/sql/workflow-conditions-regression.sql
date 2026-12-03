-- Disposable regression: pure private SQL condition primitives; no real data.
begin;
do $$
declare
 category text:='10000000-0000-4000-8000-000000000001';amount text:='10000000-0000-4000-8000-000000000002';
 flags text:='10000000-0000-4000-8000-000000000003';details text:='10000000-0000-4000-8000-000000000004';
 standard text:='10000000-0000-4000-8000-000000000005';special text:='10000000-0000-4000-8000-000000000006';flag text:='10000000-0000-4000-8000-000000000007';
 a text:='10000000-0000-4000-8000-000000000008';b text:='10000000-0000-4000-8000-000000000009';fallback text:='10000000-0000-4000-8000-000000000010';
 file_id text:='10000000-0000-4000-8000-000000000011';
 form jsonb;cfg jsonb;routes jsonb;high jsonb;contains_rule jsonb;basic jsonb;expanded jsonb;p jsonb;q jsonb;f jsonb;bad jsonb;
 role_name text;proc record;op text;expected boolean;
begin
 for proc in select p.oid,p.proname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
 where n.nspname='tw_identity' and p.proname in ('workflow_condition_nodes','workflow_validate_conditions','workflow_condition_truth','workflow_condition_projection','workflow_validate_conditional_answers','workflow_conditional_routes') loop
  foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
   if pg_catalog.has_function_privilege(role_name,proc.oid,'EXECUTE') then raise exception 'Condition primitive exposed: %',proc.proname;end if;
  end loop;
 end loop;
 form:=jsonb_build_object('title','Example','instructions','','fields',jsonb_build_array(
 jsonb_build_object('id',category,'label','Category','description','','required',true,'type','select','options',jsonb_build_array(jsonb_build_object('id',standard,'label','Standard'),jsonb_build_object('id',special,'label','Special'))),
 jsonb_build_object('id',amount,'label','Amount','description','','required',true,'type','number'),
 jsonb_build_object('id',flags,'label','Flags','description','','required',false,'type','checkboxes','options',jsonb_build_array(jsonb_build_object('id',flag,'label','Flag'))),
 jsonb_build_object('id',details,'label','Details','description','','required',true,'type','short_text')));
 routes:=jsonb_build_array(a,b,fallback);
 high:=jsonb_build_object('kind','all','rules',jsonb_build_array(jsonb_build_object('kind','compare','fieldId',category,'op','eq','value',special),jsonb_build_object('kind','compare','fieldId',amount,'op','gte','value',100)));
 contains_rule:=jsonb_build_object('kind','compare','fieldId',flags,'op','contains','value',flag);
 cfg:=jsonb_build_object('visibility',jsonb_build_array(jsonb_build_object('fieldId',details,'when',jsonb_build_object('kind','any','rules',jsonb_build_array(high,contains_rule)))),
 'routes',jsonb_build_array(jsonb_build_object('routeId',a,'when',high),jsonb_build_object('routeId',b,'when',contains_rule)),'fallbackRouteIds',jsonb_build_array(fallback));
 basic:=jsonb_build_object(category,standard,amount,99,flags,'[]'::jsonb);
 expanded:=jsonb_build_object(category,special,amount,100,flags,jsonb_build_array(flag),details,'Explanation');
 perform tw_identity.workflow_validate_conditions(form,cfg,routes);
 p:=tw_identity.workflow_validate_conditional_answers(form,cfg,routes,basic,true);
 if p->'hiddenFieldIds' is distinct from jsonb_build_array(details) or p->'answers' is distinct from basic or p->'visibleFieldIds' is distinct from jsonb_build_array(category,amount,flags) then raise exception 'Hidden required field projection mismatch';end if;
 if tw_identity.workflow_conditional_routes(form,cfg,routes,basic) is distinct from jsonb_build_array(fallback)
 or tw_identity.workflow_conditional_routes(form,cfg,routes,expanded) is distinct from jsonb_build_array(a,b)
 or tw_identity.workflow_conditional_routes(form,cfg,routes,expanded||jsonb_build_object(amount,99)) is distinct from jsonb_build_array(b)
 or tw_identity.workflow_conditional_routes(form,cfg,routes,jsonb_build_object(category,special)) is distinct from '[]'::jsonb then raise exception 'Compound routes or unknown fallback mismatch';end if;
 perform tw_identity.workflow_validate_conditional_answers(form,cfg,routes,expanded,true);
 begin perform tw_identity.workflow_validate_conditional_answers(form,cfg,routes,expanded-details,true);raise exception 'Visible required answer omitted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_validate_conditional_answers(form,cfg,routes,basic||jsonb_build_object(details,'stale'),false);raise exception 'Hidden answer accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.workflow_conditional_routes(form,cfg,routes,basic||jsonb_build_object(amount,'100'));raise exception 'Numeric string accepted';exception when invalid_parameter_value then null;end;
 foreach op in array array['eq','ne','lt','lte','gt','gte'] loop
  expected:=op in ('eq','lte','gte');
  q:=jsonb_build_object('kind','compare','fieldId',amount,'op',op,'value',100);
  if tw_identity.workflow_condition_truth(q,jsonb_build_object(amount,100)) is distinct from expected
   or tw_identity.workflow_condition_truth(q,'{}'::jsonb) is not null then raise exception 'Numeric or unknown comparison mismatch: %',op;end if;
 end loop;
 -- Earlier hidden values cannot influence later visibility or routes.
 q:=jsonb_build_object('kind','compare','fieldId',amount,'op','ne','value',100);
 bad:=jsonb_build_object('visibility',jsonb_build_array(jsonb_build_object('fieldId',amount,'when',jsonb_build_object('kind','compare','fieldId',category,'op','eq','value',special))),
 'routes',jsonb_build_array(jsonb_build_object('routeId',a,'when',q)),'fallbackRouteIds',jsonb_build_array(fallback));
 if tw_identity.workflow_conditional_routes(form,bad,jsonb_build_array(a,fallback),basic-amount) is distinct from '[]'::jsonb then raise exception 'Hidden operand triggered fallback';end if;
 -- Unknown/cyclic/forward references, wrong types and coverage fail closed.
 foreach bad in array array[
  jsonb_set(cfg,array['visibility','0','fieldId'],to_jsonb(amount)),
  jsonb_set(cfg,array['routes','0','when','rules','1','value'],to_jsonb('100'::text)),
  jsonb_set(cfg,array['fallbackRouteIds'],'[]'::jsonb),
  jsonb_set(cfg,array['fallbackRouteIds'],jsonb_build_array(a,fallback)),
  jsonb_set(cfg,array['routes','0','when','rules','0','fieldId'],to_jsonb(file_id))
 ] loop
  begin perform tw_identity.workflow_validate_conditions(form,bad,routes);raise exception 'Invalid condition accepted';exception when invalid_parameter_value then null;end;
 end loop;
 q:=high;
 for i in 1..10 loop q:=jsonb_build_object('kind','all','rules',jsonb_build_array(q,high));end loop;
 begin perform tw_identity.workflow_validate_conditions(form,jsonb_set(cfg,array['routes','0','when'],q),routes);raise exception 'Excessive rule depth accepted';exception when invalid_parameter_value then null;end;
 -- Storage integration is intentionally not enabled by a visibility rule.
 f:=jsonb_build_object('id',file_id,'label','Proof','description','','required',true,'type','attachment','minFiles',1,'maxFiles',1,'maxBytes',null,'allowedMimeTypes',jsonb_build_array('application/pdf'));
 form:=jsonb_set(form,array['fields'],(form->'fields')||jsonb_build_array(f));
 cfg:=jsonb_set(cfg,array['visibility'],(cfg->'visibility')||jsonb_build_array(jsonb_build_object('fieldId',file_id,'when',high)));
 perform tw_identity.workflow_validate_conditional_answers(form,cfg,routes,basic,false);
 begin perform tw_identity.workflow_validate_conditional_answers(form,cfg,routes,basic,true);raise exception 'Hidden attachment bypassed storage gate';exception when insufficient_privilege then null;end;
end $$;
rollback;
