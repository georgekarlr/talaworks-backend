-- A second claim against an older sequence is a conflict, even when the
-- first processor already selected this same recipient. Keep the lock,
-- access checks and the validation of a current handoff intact.
begin;
set local lock_timeout='3s';
do $patch$
declare
  target regprocedure:='tw_identity.group_dashboard_v1(jsonb)'::regprocedure;
  source text:=pg_get_functiondef(target);
  handoff text:=$reason$  if job.handler=target or length(coalesce(p_input->>'reason',''))>300
    or (job.handler is not null and coalesce(p_input->>'reason','') !~ '[^[:space:]]')
    then raise exception 'Provide a handoff reason and different handler' using errcode='22023';end if;
$reason$;
  stale text:=$revision$  if (p_input->>'caseRevision')::int is distinct from s.revision or (p_input->>'sequence')::int is distinct from coalesce(job.sequence_no,0)
     or (tw_identity.data_case_state(s.id)->>'state') not in ('received','in_review')
     then raise exception 'Refresh task' using errcode='40001';end if;
$revision$;
begin
  if strpos(source,stale||handoff)>0 then return;end if;
  if cardinality(string_to_array(source,handoff||stale))<>2
    or strpos(source,'tw_identity.stage_access_v1(s,a)<>2')=0
    or strpos(source,'select * into job from tw_identity.group_assignments_v1 where submission_id=s.id;')=0
  then raise exception 'Unexpected assignment implementation';end if;
  execute replace(source,handoff||stale,stale||handoff);
end $patch$;

-- Keep 40001 for the Worker and map only these explicit optimistic
-- conflicts to HTTP 409 at the REST boundary. Permission failures,
-- malformed input and real database faults propagate unchanged.
do $guard$
begin
  if exists (select from pg_proc where oid in
    ('public.tw_d1_staff_command(uuid,uuid,uuid,integer,text,text)'::regprocedure,
     'public.tw_group_dashboard_v1(jsonb)'::regprocedure)
    and (prosecdef or has_function_privilege('anon',oid,'execute') or not has_function_privilege('authenticated',oid,'execute')))
  then raise exception 'Unexpected RPC permissions';end if;
  if exists (select from pg_proc where oid='public.tw_d1_staff_command(uuid,uuid,uuid,integer,text,text)'::regprocedure
    and btrim(prosrc)<>$orig$select tw_identity.data_staff_command(p_org,p_group,p_id,p_revision,p_command,p_reason)$orig$ and strpos(prosrc,'TalaWorks receipt conflict')=0)
    or exists (select from pg_proc where oid='public.tw_group_dashboard_v1(jsonb)'::regprocedure
    and btrim(prosrc,E' \n\t')<>$orig$select tw_identity.group_dashboard_v1(p_input)$orig$ and strpos(prosrc,'TalaWorks assignment conflict')=0)
  then raise exception 'Review current staff RPCs';end if;
end $guard$;

create or replace function public.tw_d1_staff_command(p_org uuid,p_group uuid,p_id uuid,p_revision integer,p_command text,p_reason text)
returns jsonb language plpgsql security invoker set search_path='' as $fn$
begin
  return tw_identity.data_staff_command(p_org,p_group,p_id,p_revision,p_command,p_reason);
exception when serialization_failure then
  -- TalaWorks receipt conflict
  if sqlerrm<>'Revision conflict' then raise;end if;
  raise sqlstate 'PGRST' using message='{"code":"40001","message":"Revision conflict"}',
    detail='{"status":409,"headers":{}}';
end $fn$;

create or replace function public.tw_group_dashboard_v1(p_input jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $fn$
begin
  return tw_identity.group_dashboard_v1(p_input);
exception when serialization_failure then
  -- TalaWorks assignment conflict
  if p_input->>'action' is distinct from 'assign' or sqlerrm not in ('Refresh task','Refresh group') then raise;end if;
  raise sqlstate 'PGRST' using message='{"code":"40001","message":"Refresh task"}',
    detail='{"status":409,"headers":{}}';
end $fn$;
commit;
