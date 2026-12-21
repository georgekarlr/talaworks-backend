-- Only in a fresh disposable DB. Both the serial and two-session runs use
-- these same synthetic actors, route IDs and expected revisions.
begin;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'workflow'||i||'@example.invalid',now() from generate_series(1,4) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,4) i;
insert into tw_identity.principals(id) select id from auth.users where email like 'workflow%@example.invalid';
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users where email like 'workflow%@example.invalid';

create schema admission_test;
create function admission_test.as_actor(n int) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object(
  'sub','00000000-0000-4000-8000-'||lpad(n::text,12,'0'),
  'session_id','10000000-0000-4000-8000-'||lpad(n::text,12,'0'))::text,true);
$$;
create table admission_test.scope(org uuid,g uuid,forward uuid,decision uuid,other uuid,start_key uuid,move_key uuid,final_key uuid,
 answers jsonb,second_answers jsonb,readiness jsonb,configured jsonb,admission jsonb,guide jsonb,initial jsonb);

do $$
declare org uuid:='20000000-0000-4000-8000-000000000001';g uuid:=gen_random_uuid();owner_id uuid:='00000000-0000-4000-8000-000000000001';
 applicant uuid:='00000000-0000-4000-8000-000000000002';manager uuid:='00000000-0000-4000-8000-000000000003';
 s1 uuid:=gen_random_uuid();primary_id uuid:=gen_random_uuid();additional_id uuid:=gen_random_uuid();
 category uuid:=gen_random_uuid();amount uuid:=gen_random_uuid();details uuid:=gen_random_uuid();opt1 uuid:=gen_random_uuid();opt2 uuid:=gen_random_uuid();

 s2 uuid:=gen_random_uuid();r1 uuid:=gen_random_uuid();r2 uuid:=gen_random_uuid();r3 uuid:=gen_random_uuid();r4 uuid:=gen_random_uuid();
 rule jsonb;form jsonb;definition jsonb;conditions jsonb;bad jsonb;p jsonb;q jsonb;role_name text;
begin
 if exists(select 1 from tw_identity.data_intake_gate where workflow_conditional_admission_enabled or workflow_decisions_enabled or workflow_retention_enabled) then raise exception 'Admission open by default';end if;
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.workflow_initial_admission(uuid,uuid,integer,integer,boolean)','execute')
   or has_function_privilege(role_name,'tw_identity.workflow_applicant_admission(uuid,uuid)','execute')
  then raise exception 'Private command exposed';end if;
 end loop;
 insert into tw_identity.organizations(id,name,owner_id) values(org,'Guidance fixture',owner_id);
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(org,owner_id,true),(org,manager,false);
 insert into tw_identity.groups(id,org_id,name,owner_id,status) values(g,org,'Guided registration',owner_id,'paused');
 insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values(org,g,owner_id,'Owner'),(org,g,manager,'Manager');
 insert into tw_identity.group_intake_settings(org_id,group_id,eligibility_mode) values(org,g,'allowlist');
 insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values(org,g,applicant,owner_id);
 form:=jsonb_build_object('title','Application','instructions','','fields',jsonb_build_array(
 jsonb_build_object('id',category,'type','select','label','Category','description','','required',true,'options',jsonb_build_array(jsonb_build_object('id',opt1,'label','Standard'),jsonb_build_object('id',opt2,'label','Special'))),
 jsonb_build_object('id',amount,'type','number','label','Amount','description','','required',true),
 jsonb_build_object('id',details,'type','short_text','label','Details','description','','required',true)));

 definition:=jsonb_build_object('title','Registration','steps',jsonb_build_array(
  jsonb_build_object('id',s1,'title','Application','allowAdditional',false,'additional','[]'::jsonb,
   'primary',jsonb_build_object('id',primary_id,'definition',form),'routes',jsonb_build_array(
    jsonb_build_object('id',r1,'kind','next_step','targetStepId',s2),jsonb_build_object('id',r2,'kind','reject'))),
  jsonb_build_object('id',s2,'title','Confirmation','allowAdditional',false,'additional','[]'::jsonb,
   'primary',jsonb_build_object('id',additional_id,'definition',jsonb_build_object('title','Confirmation','instructions','','fields',jsonb_build_array(form#>'{fields,1}'))),
   'routes',jsonb_build_array(jsonb_build_object('id',r3,'kind','approve'),jsonb_build_object('id',r4,'kind','reject')))));
 rule:=jsonb_build_object('kind','all','rules',jsonb_build_array(
  jsonb_build_object('kind','compare','fieldId',category,'op','eq','value',opt2),
  jsonb_build_object('kind','compare','fieldId',amount,'op','gte','value',100)));
 conditions:=jsonb_build_object('steps',jsonb_build_array(
  jsonb_build_object('stepId',s1,'additional','[]'::jsonb,'primary',jsonb_build_object('templateId',primary_id,'conditions',jsonb_build_object(
   'visibility',jsonb_build_array(jsonb_build_object('fieldId',details,'when',rule)),
   'routes',jsonb_build_array(jsonb_build_object('routeId',r1,'when',rule)),'fallbackRouteIds',jsonb_build_array(r2)))),
  jsonb_build_object('stepId',s2,'additional','[]'::jsonb,'primary',jsonb_build_object('templateId',additional_id,'conditions',jsonb_build_object(
   'visibility','[]'::jsonb,'routes','[]'::jsonb,'fallbackRouteIds',jsonb_build_array(r3,r4))))));
 update tw_identity.data_intake_gate set workflow_retention_enabled=true,workflow_owner_deletion_enabled=true,workflow_decisions_enabled=true,workflow_outcome_directions_enabled=true,workflow_publication_enabled=true,workflow_advanced_publication_enabled=true,
  workflow_instances_enabled=true,workflow_guidance_enabled=true,workflow_history_enabled=true,workflow_transitions_enabled=true,workflow_advanced_routes_enabled=true where singleton;
 perform admission_test.as_actor(1);
 bad:=jsonb_set(definition,'{steps,0,primary,definition,fields,1,required}','false');
 perform tw_identity.workflow_publish(org,g,1,gen_random_uuid(),bad,true,null,conditions);
 perform tw_identity.workflow_publish(org,g,2,gen_random_uuid(),definition,true,null,conditions);
 begin perform tw_identity.workflow_initial_admission(org,g,2,3,true);raise exception 'Disabled gate accepted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_conditional_admission_enabled=true where singleton;
 if not (tw_identity.workflow_initial_admission(org,g,1,3,false)->'blockers' ? 'advanced-admission-review')
 then raise exception 'Optional nested routing operand accepted';end if;
 perform admission_test.as_actor(3);
 begin perform tw_identity.workflow_initial_admission(org,g,2,3,true);raise exception 'Manager configured admission';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(1);
 begin perform tw_identity.workflow_initial_admission(org,g,2,2,true);raise exception 'Stale owner revision accepted';exception when insufficient_privilege then null;end;
 p:=tw_identity.workflow_initial_admission(org,g,2,3,false);
 if p->>'ready' is distinct from 'true' or p->>'configured' is distinct from 'false' or exists(select 1 from tw_identity.workflow_admissions)
 then raise exception 'Readiness mismatch %',p;end if;
 q:=tw_identity.workflow_initial_admission(org,g,2,3,true);
 if q->>'groupRevision' is distinct from '4' or q->>'configured' is distinct from 'true'
  or tw_identity.workflow_initial_admission(org,g,2,4,true) is distinct from q
  or (select count(*) from tw_identity.audit where event='workflow_initial_admission')<>1 then raise exception 'Selection not idempotent';end if;
 insert into admission_test.scope(org,g,forward,decision,other,start_key,move_key,final_key,answers,second_answers,readiness,configured)
 values(org,g,r1,r3,r4,gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),jsonb_build_object(category::text,opt2,amount::text,100,details::text,'Sample'),jsonb_build_object(amount::text,100),p,q);
 perform admission_test.as_actor(2);
 begin perform tw_identity.workflow_start(org,g,2,gen_random_uuid());raise exception 'Paused admission opened';exception when insufficient_privilege then null;end;
 update tw_identity.groups set status='active' where id=g;
 perform admission_test.as_actor(4);
 begin perform tw_identity.workflow_applicant_admission(org,g);raise exception 'Unlisted applicant admitted';exception when insufficient_privilege then null;end;
 perform admission_test.as_actor(2);
 begin perform tw_identity.workflow_start(org,g,1,gen_random_uuid());raise exception 'Superseded version admitted';exception when insufficient_privilege then null;end;
 update tw_identity.data_intake_gate set workflow_conditional_admission_enabled=false where singleton;
 begin perform tw_identity.workflow_start(org,g,2,gen_random_uuid());raise exception 'Disabled admission started';exception when insufficient_privilege then null;end;
 if exists(select 1 from tw_identity.workflow_applications) then raise exception 'Failed start left partial rows';end if;
 update tw_identity.data_intake_gate set workflow_conditional_admission_enabled=true where singleton;
 p:=tw_identity.workflow_applicant_admission(org,g);
 q:=tw_identity.workflow_group_guide(org,g,2);
 if p->>'canStart' is distinct from 'true' or q->>'kind' is distinct from 'conditional' then raise exception 'Admission or guide mismatch';end if;
 update admission_test.scope set admission=p,guide=q;
end $$;

create function admission_test.start_case() returns jsonb language plpgsql as $$
declare c admission_test.scope%rowtype;
begin
 perform admission_test.as_actor(2);
 select * into strict c from admission_test.scope;
 return tw_identity.workflow_start(c.org,c.g,2,c.start_key);
end $$;

create function admission_test.submit_step(seq int) returns void language plpgsql as $$
declare c admission_test.scope%rowtype;v tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;p jsonb;
begin
 perform admission_test.as_actor(2);
 select * into strict c from admission_test.scope;
 select * into strict v from tw_identity.workflow_visits;
 select x.* into strict u from tw_identity.workflow_submission_units x join tw_identity.workflow_step_instances s on s.id=x.step_instance_id where s.sequence=seq;
 if seq=1 then
  if v.version<>2 or (tw_identity.workflow_applicant_admission(c.org,c.g)->>'canStart') is distinct from 'false' then raise exception 'Repeat guard missing';end if;
  begin perform tw_identity.workflow_start(c.org,c.g,2,gen_random_uuid());raise exception 'Duplicate application';exception when serialization_failure then null;end;
  p:=admission_test.start_case();
  update admission_test.scope set initial=p;
  perform tw_identity.workflow_save_submission(c.org,c.g,v.application_id,v.id,u.step_instance_id,u.id,1,1,c.answers,false);
  if tw_identity.workflow_unit_detail(c.org,c.g,v.application_id,v.id,u.step_instance_id,u.id,'applicant')->'answers' is distinct from c.answers then raise exception 'Draft changed';end if;
 end if;
 perform tw_identity.workflow_save_submission(c.org,c.g,v.application_id,v.id,u.step_instance_id,u.id,
  case seq when 1 then 2 else 5 end,case seq when 1 then 2 else 1 end,case seq when 1 then c.answers else c.second_answers end,true);
end $$;

create function admission_test.accept_step(seq int,who int) returns jsonb language plpgsql as $$
declare c admission_test.scope%rowtype;v tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;
begin
 perform admission_test.as_actor(who);
 select * into strict c from admission_test.scope;
 select * into strict v from tw_identity.workflow_visits;
 select x.* into strict u from tw_identity.workflow_submission_units x join tw_identity.workflow_step_instances s on s.id=x.step_instance_id where s.sequence=seq;
 return tw_identity.workflow_accept_submission(c.org,c.g,v.application_id,v.id,u.step_instance_id,u.id,
  case seq when 1 then 3 else 6 end,case seq when 1 then 3 else 2 end);
end $$;

create function admission_test.decide(seq int,who int,alternative boolean default false) returns jsonb language plpgsql as $$
declare c admission_test.scope%rowtype;v tw_identity.workflow_visits%rowtype;s uuid;
begin
 perform admission_test.as_actor(who);
 select * into strict c from admission_test.scope;
 select * into strict v from tw_identity.workflow_visits;
 select id into strict s from tw_identity.workflow_step_instances where sequence=seq;
 return tw_identity.workflow_transition(c.org,c.g,v.application_id,v.id,s,
  case when seq=1 then c.forward when alternative then c.other else c.decision end,
  case seq when 1 then 4 else 7 end,3,
  case when seq=1 then c.move_key when alternative then gen_random_uuid() else c.final_key end,false);
end $$;
commit;
