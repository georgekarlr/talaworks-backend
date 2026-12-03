\set ON_ERROR_STOP on
begin;
-- Synthetic rows, no real application data or storage.
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'workflow'||i||'@example.invalid',now() from generate_series(1,4) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,4) i;
insert into tw_identity.principals(id) select id from auth.users where email like 'workflow%@example.invalid';
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users where email like 'workflow%@example.invalid';
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001';g uuid:=gen_random_uuid();other uuid:=gen_random_uuid();
 owner_id uuid:='00000000-0000-4000-8000-000000000001';applicant uuid:='00000000-0000-4000-8000-000000000002';manager uuid:='00000000-0000-4000-8000-000000000003';
 s1 uuid:=gen_random_uuid();s2 uuid:=gen_random_uuid();target_step uuid:=gen_random_uuid();primary_id uuid:=gen_random_uuid();second_id uuid:=gen_random_uuid();
 category uuid:=gen_random_uuid();amount uuid:=gen_random_uuid();details uuid:=gen_random_uuid();opt1 uuid:=gen_random_uuid();opt2 uuid:=gen_random_uuid();
 next_route uuid:=gen_random_uuid();transfer_route uuid:=gen_random_uuid();approve_route uuid:=gen_random_uuid();reject_route uuid:=gen_random_uuid();second_route uuid:=gen_random_uuid();
 form jsonb;definition jsonb;target_definition jsonb;conditions jsonb;cfg jsonb;high_rule jsonb;low_rule jsonb;approve_rule jsonb;empty_cfg jsonb;
 answers jsonb;p jsonb;q jsonb;expected_routes jsonb;actual_routes jsonb;expected_outcome text;selected_route uuid;denied_route uuid;
 journey uuid;visit_id_var uuid;step_instance uuid;unit_id uuid;key_id uuid;v tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;
 vr integer;sr integer;role_name text;scenario integer;dest_id uuid;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_advanced_routes_enabled) then raise exception 'Advanced route gate enabled by default';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_require_advanced_routes()','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_route_matches(tw_identity.workflow_visits,tw_identity.workflow_step_instances,uuid)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_transition(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,uuid,boolean,text,text)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_transition(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,uuid,boolean)','EXECUTE')
   or has_function_privilege(role_name,'tw_identity.workflow_available_routes(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
  then raise exception 'Advanced route command exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Guidance fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true),(org,manager,false);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Guided registration',owner_id,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner'),(org,g,manager,'Manager');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,g,applicant,owner_id);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(other,org,'Receiving group',owner_id,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,other,owner_id,'Owner');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,other,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,other,applicant,owner_id);
 form:=jsonb_build_object('title','Application','instructions','','fields',jsonb_build_array(
 jsonb_build_object('id',category,'type','select','label','Category','description','','required',true,'options',jsonb_build_array(jsonb_build_object('id',opt1,'label','Standard'),jsonb_build_object('id',opt2,'label','Special'))),
 jsonb_build_object('id',amount,'type','number','label','Amount','description','','required',false),
 jsonb_build_object('id',details,'type','short_text','label','Details','description','','required',false)));
 target_definition:=jsonb_build_object('title','Receiving workflow','steps',jsonb_build_array(jsonb_build_object('id',target_step,'title','Receiving step','allowAdditional',false,'primary',jsonb_build_object('id',gen_random_uuid(),'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'kind','approve')))));
 definition:=jsonb_build_object('title','Advanced workflow','steps',jsonb_build_array(
 jsonb_build_object('id',s1,'title','Assessment','allowAdditional',false,'primary',jsonb_build_object('id',primary_id,'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(
 jsonb_build_object('id',next_route,'kind','next_step','targetStepId',s2),jsonb_build_object('id',transfer_route,'kind','next_group','targetGroupId',other,'targetVersion',1,'targetStepId',target_step),jsonb_build_object('id',approve_route,'kind','approve'),jsonb_build_object('id',reject_route,'kind','reject'))),
 jsonb_build_object('id',s2,'title','Second step','allowAdditional',false,'primary',jsonb_build_object('id',second_id,'definition',form),'additional','[]'::jsonb,'routes',jsonb_build_array(jsonb_build_object('id',second_route,'kind','approve')))));
 high_rule:=jsonb_build_object('kind','all','rules',jsonb_build_array(jsonb_build_object('kind','compare','fieldId',category,'op','eq','value',opt2),jsonb_build_object('kind','compare','fieldId',amount,'op','gte','value',100)));
 low_rule:=jsonb_build_object('kind','all','rules',jsonb_build_array(jsonb_build_object('kind','compare','fieldId',category,'op','eq','value',opt2),jsonb_build_object('kind','compare','fieldId',amount,'op','lt','value',100)));
 approve_rule:=jsonb_build_object('kind','any','rules',jsonb_build_array(
 jsonb_build_object('kind','all','rules',jsonb_build_array(jsonb_build_object('kind','compare','fieldId',category,'op','eq','value',opt1),jsonb_build_object('kind','compare','fieldId',amount,'op','gte','value',100))),
 jsonb_build_object('kind','all','rules',jsonb_build_array(jsonb_build_object('kind','compare','fieldId',category,'op','eq','value',opt2),jsonb_build_object('kind','compare','fieldId',amount,'op','gte','value',200)))));
 cfg:=jsonb_build_object('visibility',jsonb_build_array(jsonb_build_object('fieldId',details,'when',high_rule)),
 'routes',jsonb_build_array(jsonb_build_object('routeId',next_route,'when',high_rule),jsonb_build_object('routeId',transfer_route,'when',low_rule),jsonb_build_object('routeId',approve_route,'when',approve_rule)),'fallbackRouteIds',jsonb_build_array(reject_route));
 empty_cfg:=jsonb_build_object('visibility','[]'::jsonb,'routes','[]'::jsonb,'fallbackRouteIds',jsonb_build_array(second_route));
 conditions:=jsonb_build_object('steps',jsonb_build_array(
 jsonb_build_object('stepId',s1,'primary',jsonb_build_object('templateId',primary_id,'conditions',cfg),'additional','[]'::jsonb),
 jsonb_build_object('stepId',s2,'primary',jsonb_build_object('templateId',second_id,'conditions',empty_cfg),'additional','[]'::jsonb)));
 update tw_identity.data_intake_gate set workflow_publication_enabled=true,workflow_advanced_publication_enabled=true,workflow_instances_enabled=true,workflow_transitions_enabled=true,workflow_outcome_directions_enabled=true where singleton;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform tw_identity.workflow_publish(org,other,1,gen_random_uuid(),target_definition,true);
 perform tw_identity.workflow_publish(org,g,1,gen_random_uuid(),definition,true,null::jsonb,conditions);
 perform tw_identity.workflow_accept_route(org,g,1,s1,transfer_route,other,2,true);
 update tw_identity.groups set status='active' where id in (g,other);
 insert into tw_identity.workflow_admissions values(org,other,1);
 begin insert into tw_identity.workflow_admissions values(org,g,1);raise exception 'Advanced source admitted';exception when insufficient_privilege then null;end;
 -- Independent rollback subtransactions permit the same synthetic applicant
 -- to exercise each outcome without weakening repeat-application policy.
 for scenario in 1..6 loop
  begin
   selected_route:=null;expected_outcome:=null;
   case scenario
    when 1 then answers:=jsonb_build_object(category::text,opt2,amount::text,100);expected_routes:=jsonb_build_array(next_route);selected_route:=next_route;expected_outcome:='next_step';
    when 2 then answers:=jsonb_build_object(category::text,opt2,amount::text,99);expected_routes:=jsonb_build_array(transfer_route);selected_route:=transfer_route;expected_outcome:='next_group';
    when 3 then answers:=jsonb_build_object(category::text,opt1,amount::text,100);expected_routes:=jsonb_build_array(approve_route);selected_route:=approve_route;expected_outcome:='approve';
    when 4 then answers:=jsonb_build_object(category::text,opt1,amount::text,99);expected_routes:=jsonb_build_array(reject_route);selected_route:=reject_route;expected_outcome:='reject';
    when 5 then answers:=jsonb_build_object(category::text,opt1);expected_routes:='[]'::jsonb;
    when 6 then answers:=jsonb_build_object(category::text,opt2,amount::text,200);expected_routes:=jsonb_build_array(next_route,approve_route);selected_route:=approve_route;expected_outcome:='approve';
   end case;
   denied_route:=case when selected_route=reject_route then approve_route else reject_route end;
   key_id:=gen_random_uuid();
   insert into tw_identity.workflow_applications(org_id,applicant_id,creation_key) values(org,applicant,gen_random_uuid()) returning id into journey;
   -- Disposable fixture only; restore the one visit guard before commands.
   alter table tw_identity.workflow_visits disable trigger workflow_visit_version_guard;
   insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(org,journey,g,1,1) returning * into v;
   alter table tw_identity.workflow_visits enable trigger workflow_visit_version_guard;
   u:=tw_identity.workflow_open_step(v,s1,1);visit_id_var:=v.id;step_instance:=u.step_instance_id;unit_id:=u.id;
   perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
   p:=tw_identity.workflow_save_submission(org,g,journey,visit_id_var,step_instance,unit_id,1,1,answers,true);
   perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
   begin perform tw_identity.workflow_available_routes(org,g,journey,visit_id_var,step_instance);raise exception 'Disabled advanced preview';exception when insufficient_privilege then null;end;
   update tw_identity.data_intake_gate set workflow_advanced_routes_enabled=true where singleton;
   q:=tw_identity.workflow_available_routes(org,g,journey,visit_id_var,step_instance);
   if q->>'ready' is distinct from 'false' or q->'routes' is distinct from '[]'::jsonb then raise exception 'Unaccepted primary exposed routes';end if;
   p:=tw_identity.workflow_accept_submission(org,g,journey,visit_id_var,step_instance,unit_id,2,2);
   vr:=(p->>'visitRevision')::integer;sr:=(p->>'stepRevision')::integer;
   q:=tw_identity.workflow_available_routes(org,g,journey,visit_id_var,step_instance);
   select coalesce(jsonb_agg(e.value->'routeId' order by e.pos),'[]'::jsonb) into actual_routes from jsonb_array_elements(q->'routes') with ordinality e(value,pos);
   if q->>'ready' is distinct from 'true' or actual_routes is distinct from expected_routes then raise exception 'Route mismatch scenario %: %',scenario,actual_routes;end if;
   begin perform tw_identity.workflow_transition(org,g,journey,visit_id_var,step_instance,denied_route,vr,sr,key_id,false);raise exception 'Legacy wrapper bypassed advanced condition';exception when insufficient_privilege then null;end;
   begin perform tw_identity.workflow_transition(org,g,journey,visit_id_var,step_instance,denied_route,vr,sr,key_id,false,'custom','Denied');raise exception 'Directions overload bypassed advanced condition';exception when insufficient_privilege then null;end;
   if selected_route is not null then
    update tw_identity.data_intake_gate set workflow_advanced_routes_enabled=false where singleton;
    begin perform tw_identity.workflow_transition(org,g,journey,visit_id_var,step_instance,selected_route,vr,sr,key_id,false);raise exception 'Disabled advanced transition';exception when insufficient_privilege then null;end;
    update tw_identity.data_intake_gate set workflow_advanced_routes_enabled=true where singleton;
    begin perform tw_identity.workflow_transition(org,g,journey,visit_id_var,step_instance,selected_route,vr-1,sr,key_id,false);raise exception 'Stale transition accepted';exception when serialization_failure then null;end;
    p:=tw_identity.workflow_transition(org,g,journey,visit_id_var,step_instance,selected_route,vr,sr,key_id,false,'custom','Fixture directions');
    if p->>'outcome' is distinct from expected_outcome or (select count(*) from tw_identity.workflow_transition_receipts where visit_id=visit_id_var)<>1
     or (select count(*) from tw_identity.workflow_chat_entries where visit_id=visit_id_var and outcome_directions='Fixture directions')<>1 then raise exception 'Outcome mismatch scenario %',scenario;end if;
    if tw_identity.workflow_transition(org,g,journey,visit_id_var,step_instance,selected_route,vr,sr,key_id,false,'custom','Fixture directions') is distinct from p then raise exception 'Receipt replay changed';end if;
    update tw_identity.data_intake_gate set workflow_advanced_routes_enabled=false where singleton;
    begin perform tw_identity.workflow_transition(org,g,journey,visit_id_var,step_instance,selected_route,vr,sr,key_id,false,'custom','Fixture directions');raise exception 'Disabled advanced replay';exception when insufficient_privilege then null;end;
    if scenario=1 and (p#>>'{next,stepInstanceId}' is null or not exists(select 1 from tw_identity.workflow_step_instances where visit_id=visit_id_var and step_id=s2 and state='awaiting_submission')) then raise exception 'Next step missing';end if;
    if scenario=2 then
     select id into strict dest_id from tw_identity.workflow_visits where application_id=journey and group_id=other and state='active' and visit_number=2;
     if exists(select 1 from tw_identity.workflow_chat_entries where visit_id=dest_id and outcome_directions is not null) then raise exception 'Source directions leaked';end if;
    end if;
   else
    if exists(select 1 from tw_identity.workflow_transition_receipts where visit_id=visit_id_var) then raise exception 'Unknown condition created receipt';end if;
    if (select state from tw_identity.workflow_visits where id=visit_id_var)<>'active' then raise exception 'Unknown condition mutated visit';end if;
   end if;
   raise exception 'Rollback completed synthetic scenario' using errcode='ZX001';
  exception when sqlstate 'ZX001' then null;
  end;
 end loop;
 if exists(select 1 from tw_identity.workflow_visits where group_id=g) or exists(select 1 from tw_identity.workflow_admissions where group_id=g) then raise exception 'Synthetic scenario leaked state';end if;
end $$;
rollback;
