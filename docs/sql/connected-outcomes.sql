-- One atomic migration. No changes to existing published definitions or applications.
set local lock_timeout='4s';

create table tw_identity.group_connections_v1(
 id uuid primary key default gen_random_uuid(), org_id uuid not null, source_id uuid not null,
 target_id uuid not null, target_version integer not null, accepted_by uuid not null, source_owner uuid not null,
 accepted_at timestamptz not null default now(), expires_at timestamptz not null default now()+interval '90 days',
 revoked_at timestamptz, check(source_id<>target_id),
 foreign key(org_id,source_id) references tw_identity.groups(org_id,id),
 foreign key(org_id,target_id,target_version) references tw_identity.intake_rule_versions(org_id,group_id,version)
);
create unique index connection_active_v1 on tw_identity.group_connections_v1(org_id,target_id,source_id) where revoked_at is null;
create index connection_source_v1 on tw_identity.group_connections_v1(org_id,source_id) where revoked_at is null;
create table tw_identity.connected_visits_v1(
 org_id uuid not null,
 source_id uuid primary key references tw_identity.data_submissions(id),
 connection_id uuid not null references tw_identity.group_connections_v1(id),
 child_id uuid unique references tw_identity.data_submissions(id),
 chosen_at timestamptz not null default now(), check(child_id is distinct from source_id)
);
alter table tw_identity.group_connections_v1 enable row level security;
alter table tw_identity.connected_visits_v1 enable row level security;
revoke all on tw_identity.group_connections_v1,tw_identity.connected_visits_v1 from public,anon,authenticated,service_role;

create function tw_identity.connection_valid_v1(c tw_identity.group_connections_v1) returns boolean
language sql stable security definer set search_path='' as $$
 select c.revoked_at is null and c.expires_at>statement_timestamp() and exists(
 select 1 from tw_identity.groups s join tw_identity.groups t on t.org_id=s.org_id
 join tw_identity.intake_rule_versions v on v.org_id=t.org_id and v.group_id=t.id and v.version=c.target_version
 where s.org_id=c.org_id and s.id=c.source_id and t.id=c.target_id
 and s.owner_id=c.source_owner and t.owner_id=c.accepted_by and s.status<>'archived' and t.status<>'archived'
 and tw_identity.member_of(s.org_id,s.owner_id) and tw_identity.member_of(t.org_id,t.owner_id)
 and not exists(select 1 from tw_identity.intake_rule_versions newer where newer.org_id=t.org_id and newer.group_id=t.id and newer.version>v.version)
 and not exists(select 1 from jsonb_array_elements(v.interactive_definition->'forms') f where f->'outcome'->>'next' in ('optional','required')))
$$;
create function tw_identity.outcome_for_v1(r tw_identity.data_submissions) returns jsonb
language sql stable security definer set search_path='' as $$
 select f->'outcome' from tw_identity.intake_rule_versions v,
 lateral jsonb_array_elements(v.interactive_definition->'forms') f
 where v.org_id=r.org_id and v.group_id=r.group_id and v.version=r.rule_version
 and f->>'id'=r.interactive_state->'path'->>-1 and r.interactive_state->>'screen'='review'
$$;
create function tw_identity.validate_outcome_v1(o uuid,g uuid,f jsonb,live boolean) returns void
language plpgsql security definer set search_path='' as $$
declare p jsonb:=f->'outcome'; role_name text:=p->>'role'; nxt text:=p->>'next'; independent boolean;
begin
 if p is null then return;end if;
 if jsonb_typeof(p)<>'object' or p-array['role','independent','next','connection']<>'{}'::jsonb
  or coalesce(role_name,'') not in ('standard','Owner','Approver','Manager','information')
  or jsonb_typeof(p->'independent') is distinct from 'boolean' or coalesce(nxt,'') not in ('finish','optional','required')
  or (nxt='finish' and p ? 'connection') or (nxt<>'finish' and coalesce(p->>'connection','') !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
 then raise exception 'Check outcome settings' using errcode='22023';end if;
 independent:=(p->>'independent')::boolean;
 if role_name='information' and (independent or nxt='required') then raise exception 'An official decision needs staff review' using errcode='22023';end if;
 if not live then return;end if;
 if f->>'fallback'<>'review' and not exists(select 1 from jsonb_array_elements(f->'rules') x where x->>'to'='review') then
  raise exception 'Outcome needs review destination' using errcode='23514';end if;
 if role_name<>'information' and not exists(
  select 1 from tw_identity.group_grants a where a.org_id=o and a.group_id=g and a.preset in ('Owner','Manager','Approver')
   and (role_name='standard' or a.preset=role_name) and tw_identity.member_of(o,a.principal_id)
   and (not independent or exists(select 1 from tw_identity.group_grants b where b.org_id=o and b.group_id=g
     and b.principal_id<>a.principal_id and b.preset in ('Owner','Manager','Approver','Processor') and tw_identity.member_of(o,b.principal_id))))
 then raise exception 'Missing approver or independent processor' using errcode='23514';end if;
 if nxt<>'finish' and not exists(select 1 from tw_identity.group_connections_v1 c join tw_identity.groups t on t.id=c.target_id and t.org_id=o
  where c.id=(p->>'connection')::uuid and c.org_id=o and c.source_id=g and tw_identity.connection_valid_v1(c)
  and t.status='active' and tw_identity.intake_allows_v1(o,t.id))
 then raise exception 'Receiving group unavailable' using errcode='23514';end if;
end $$;

-- Validate the extension at save and publication. Preserve the existing full graph and attachment checks.
create function tw_identity.outcome_definition_v1() returns trigger language plpgsql security definer set search_path='' as $$
declare f jsonb; publishing boolean:=tg_table_name='intake_rule_versions'; def jsonb;
begin
 if publishing then def:=new.interactive_definition;else def:=new.definition;end if;
 for f in select value from jsonb_array_elements(def->'forms') loop
  perform tw_identity.validate_outcome_v1(new.org_id,new.group_id,f,publishing);
  if publishing and f ? 'outcome' and tw_identity.data_staff_role(new.org_id,new.group_id,tw_identity.actor()) is distinct from 'Owner'
  then raise exception 'Owner publication required' using errcode='42501';end if;
 end loop;
 return new;
end $$;
create trigger outcome_design_v1 before insert or update on tw_identity.form_design_v1 for each row execute function tw_identity.outcome_definition_v1();
create trigger outcome_publish_v1 before insert on tw_identity.intake_rule_versions for each row execute function tw_identity.outcome_definition_v1();

create function tw_identity.decision_permitted_v1(r tw_identity.data_submissions,a uuid,cmd text) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare p jsonb:=tw_identity.outcome_for_v1(r); role_name text; decision text;
begin
 if p is null then return true;end if;
 if a is null or r.applicant_id=a or p->>'role'='information' then return false;end if;
 role_name:=tw_identity.data_staff_role(r.org_id,r.group_id,a);
 if cmd='start_review' then
  if (p->>'independent')::boolean and not exists(select 1 from tw_identity.group_grants k
    where k.org_id=r.org_id and k.group_id=r.group_id and k.principal_id not in (a,r.applicant_id)
    and k.preset in ('Owner','Manager','Approver') and (p->>'role'='standard' or p->>'role'=k.preset)
    and tw_identity.member_of(r.org_id,k.principal_id)) then return false;end if;
  return role_name in ('Owner','Manager','Processor','Approver');
 end if;
 if role_name is null or role_name not in ('Owner','Manager','Approver') or p->>'role' not in ('standard',role_name)
  or r.interactive_state ? 'request' then return false;end if;
 if (p->>'independent')::boolean and (not exists(select 1 from tw_identity.data_case_events e where e.submission_id=r.id and e.state='in_review')
  or exists(select 1 from tw_identity.data_case_events e where e.submission_id=r.id and e.state='in_review' and e.actor_id=a)
  or exists(select 1 from tw_identity.audit l where l.org_id=r.org_id and l.target_id=r.id and l.event='interactive_request' and l.actor_id=a))
 then return false;end if;
 if cmd='close' and p->>'next'='required' then
  select w.decision into decision from tw_identity.data_case_workflow w where w.submission_id=r.id;
  if decision='approved' and not exists(select 1 from tw_identity.connected_visits_v1 v join tw_identity.data_submissions s on s.id=v.child_id
    where v.source_id=r.id and s.applicant_id=r.applicant_id and s.status='submitted') then return false;end if;
 end if;
 return true;
end $$;

-- Keep the existing ACL, validation and projection. Fail the transaction if either predecessor changed.
do $patch$
declare src text; old text; replacement text;
begin
 src:=pg_get_functiondef('tw_identity.flow_publish_v1()'::regprocedure);
 old:=$match$f-array['id','title','instructions','stage','items','rules','fallback']$match$;
 if strpos(src,old)=0 then raise exception 'Unexpected form publisher';end if;
 execute replace(src,old,replace(old,']',',''outcome'']'));
 src:=pg_get_functiondef('tw_identity.data_staff_detail(uuid,uuid,uuid)'::regprocedure);
 old:=$match$return jsonb_build_object('submission',$match$;
 if strpos(src,old)=0 then raise exception 'Unexpected review projection';end if;
 replacement:=$extra$if r.interactive_state is not null then
   allowed:=array(select command from unnest(allowed) command where tw_identity.decision_permitted_v1(r,a,command));
  end if;
  $extra$;
 execute replace(src,old,replacement||old);
 src:=pg_get_functiondef('tw_identity.flow_command_v1(jsonb)'::regprocedure);
 old:=$match$can_request:=coalesce(role_name in$match$;
 if strpos(src,old)=0 then raise exception 'Unexpected correction policy';end if;
 replacement:=$extra$can_request:=coalesce((
  not coalesce((tw_identity.outcome_for_v1(r)->>'independent')::boolean,false)
  or exists(select 1 from tw_identity.group_grants k where k.org_id=o and k.group_id=g
   and k.principal_id not in (a,r.applicant_id)
   and tw_identity.decision_permitted_v1(r,k.principal_id,'approve'))
 ) and role_name in$extra$;
 execute replace(src,old,replacement);
end $patch$;

-- Installations with the organization ledger must charge both relations. Existing row sizes stay unchanged.
do $quota$
declare src text; old text; tbl text;
begin
 if to_regprocedure('tw_identity.account_database_quota_v1()') is null then return;end if;
 src:=pg_get_functiondef('tw_identity.database_quota_scope_v1(text,jsonb)'::regprocedure);
 old:=$match$WHEN p_table IN ('approval_output_rule_versions',$match$;
 if strpos(src,old)=0 then raise exception 'Unexpected quota scope';end if;
 execute replace(src,old,old||$extra$'group_connections_v1','connected_visits_v1',$extra$);
 src:=pg_get_functiondef('tw_identity.account_database_quota_v1()'::regprocedure);
 old:=$match$TG_TABLE_NAME NOT IN ('approval_output_drafts',$match$;
 if strpos(src,old)=0 then raise exception 'Unexpected quota trigger';end if;
 execute replace(src,old,old||$extra$'group_connections_v1','connected_visits_v1',$extra$);
 foreach tbl in array array['group_connections_v1','connected_visits_v1'] loop
  execute format('create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.%I for each row execute function tw_identity.account_database_quota_v1()',tbl);
  execute format('create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.%I for each statement execute function tw_identity.deny_unmetered_database_truncate_v1()',tbl);
 end loop;
end $quota$;

-- Informational completion must have a closed event, no official decision and no output release.
alter table tw_identity.data_case_workflow
 drop constraint data_case_workflow_check,
 add constraint data_case_workflow_check check (
 (state='in_review' and decision is null and closed_at is null) or
 (state in ('approved','rejected') and decision is not null and decision=state and closed_at is null) or
 (state='closed' and closed_at is not null));
create function tw_identity.enforce_outcome_v1() returns trigger language plpgsql security definer set search_path='' as $$
declare r tw_identity.data_submissions%rowtype; p jsonb; cmd text;
begin
 select * into strict r from tw_identity.data_submissions where id=new.submission_id;
 p:=tw_identity.outcome_for_v1(r);
 if new.state='closed' and new.decision is null then
  if tg_op<>'INSERT' or p->>'role' is distinct from 'information' or r.status<>'submitted' or r.applicant_id is distinct from tw_identity.actor()
    or exists(select 1 from tw_identity.output_receipts where submission_id=r.id) then raise exception 'Invalid closure' using errcode='42501';end if;
 elsif p is not null then
  cmd:=case new.state when 'in_review' then 'start_review' when 'approved' then 'approve' when 'rejected' then 'reject' else 'close' end;
  if not coalesce(tw_identity.decision_permitted_v1(r,tw_identity.actor(),cmd),false) then raise exception 'Decision restricted' using errcode='42501';end if;
 end if;
 return new;
end $$;
create trigger enforce_outcome_v1 before insert or update on tw_identity.data_case_workflow for each row execute function tw_identity.enforce_outcome_v1();

create function tw_identity.finish_information_v1() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tw_identity.outcome_for_v1(new)->>'role'='information' then
  if exists(select 1 from tw_identity.approval_output_rule_versions x where x.org_id=new.org_id and x.group_id=new.group_id
    and x.rule_version=new.rule_version and x.policy<>'status_only') then raise exception 'Output requires staff decision' using errcode='23514';end if;
  insert into tw_identity.data_case_workflow(submission_id,state,closed_at) values(new.id,'closed',now());
  insert into tw_identity.data_case_events(submission_id,revision,actor_id,state,reason)
   values(new.id,new.revision,new.applicant_id,'closed','Information received. No approval was issued.');
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(new.applicant_id,new.org_id,'data_case_close',new.id);
 end if;
 return new;
end $$;
create trigger zzz_finish_information_v1 after update on tw_identity.data_submissions for each row
 when (old.status='draft' and new.status='submitted' and new.interactive_state is not null) execute function tw_identity.finish_information_v1();

create function tw_identity.check_information_outputs_v1() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.policy<>'status_only' and exists(select 1 from tw_identity.intake_rule_versions v,
  lateral jsonb_array_elements(v.interactive_definition->'forms') f
  where v.org_id=new.org_id and v.group_id=new.group_id and v.version=new.rule_version and f->'outcome'->>'role'='information')
 then raise exception 'Information only cannot release documents' using errcode='23514';end if;
 return new;
end $$;
create trigger information_outputs_v1 before insert or update on tw_identity.approval_output_rule_versions
 for each row execute function tw_identity.check_information_outputs_v1();

create function tw_identity.connection_settings_v1(o uuid,g uuid,a uuid,p jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare cmd text:=p->>'action'; src uuid:=(p->>'sourceId')::uuid; cid uuid:=(p->>'connectionId')::uuid;
 t tw_identity.groups%rowtype; source_owner_id uuid; ver int; links jsonb; owner_role text;
begin
 if cmd<>'links' then perform tw_identity.group_directory_lock(o,a);end if;
 owner_role:=tw_identity.data_staff_role(o,g,a);
 select * into strict t from tw_identity.groups where org_id=o and id=g;
 if owner_role is null or owner_role not in ('Owner','Manager') or t.status='archived' then raise exception 'Access denied' using errcode='42501';end if;
 select max(version) into ver from tw_identity.intake_rule_versions where org_id=o and group_id=g;
 if cmd<>'links' then
  if owner_role<>'Owner' or t.owner_id<>a or p->'confirm' is distinct from 'true'::jsonb then raise exception 'Owner only' using errcode='42501';end if;
  if t.revision is distinct from (p->>'expectedRevision')::int then raise exception 'Stale group' using errcode='40001';end if;
  if cmd='accept' then
   if ver is null or ver is distinct from (p->>'targetVersion')::int or src=g then raise exception 'Published version required' using errcode='23514';end if;
   select owner_id into source_owner_id from tw_identity.groups where org_id=o and id=src and status<>'archived';
   if not found then raise exception 'Unavailable source' using errcode='42501';end if;
   if exists(select 1 from tw_identity.group_connections_v1 c where c.org_id=o and c.source_id=src and c.target_id=g and tw_identity.connection_valid_v1(c))
    then raise exception 'Already accepted' using errcode='40001';end if;
   update tw_identity.group_connections_v1 set revoked_at=now() where org_id=o and source_id=src and target_id=g and revoked_at is null;
   select id into cid from tw_identity.group_connections_v1 where org_id=o and source_id=src and target_id=g
    and source_owner=source_owner_id and target_version=ver and accepted_by=a order by accepted_at desc limit 1;
   if found then
    update tw_identity.group_connections_v1 set revoked_at=null,accepted_at=now(),expires_at=now()+interval '90 days' where id=cid;
   else
    insert into tw_identity.group_connections_v1(org_id,source_id,target_id,target_version,accepted_by,source_owner)
     values(o,src,g,ver,a,source_owner_id) returning id into cid;
   end if;
   if not exists(select 1 from tw_identity.group_connections_v1 c where c.id=cid and tw_identity.connection_valid_v1(c))
    then raise exception 'Destination cannot receive visits' using errcode='23514';end if;
  elsif cmd='revoke' then
   update tw_identity.group_connections_v1 set revoked_at=now() where org_id=o and target_id=g and id=cid and revoked_at is null;
   if not found then raise exception 'Permission changed' using errcode='40001';end if;
  else raise exception 'Unknown action' using errcode='22023';end if;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,o,'group_connection_'||cmd,cid);
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'incoming',c.target_id=g,'name',other.name,
  'version',c.target_version,'valid',tw_identity.connection_valid_v1(c),'expiresAt',c.expires_at,
  'available',dest.status='active' and tw_identity.intake_allows_v1(o,dest.id)) order by other.name,c.id),'[]') into links
 from tw_identity.group_connections_v1 c join tw_identity.groups other on other.org_id=o and other.id=case when c.target_id=g then c.source_id else c.target_id end
 join tw_identity.groups dest on dest.org_id=o and dest.id=c.target_id
 where c.org_id=o and (c.source_id=g or c.target_id=g) and c.revoked_at is null;
 return jsonb_build_object('organizationId',o,'groupId',g,'revision',t.revision,'version',ver,'links',links);
end $$;

create function tw_identity.connected_outcomes_v1(p_input jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); o uuid:=(p_input->>'organizationId')::uuid; g uuid:=(p_input->>'groupId')::uuid;
 cmd text:=p_input->>'action'; sid uuid:=(p_input->>'submissionId')::uuid;
 r tw_identity.data_submissions%rowtype; p jsonb; w tw_identity.data_case_workflow%rowtype;
 c tw_identity.group_connections_v1%rowtype; v tw_identity.connected_visits_v1%rowtype;
 child tw_identity.data_submissions%rowtype; parent uuid; target text; info jsonb; allowed boolean; ready boolean; action_state text;
begin
 if a is null or o is null or g is null or jsonb_typeof(p_input) is distinct from 'object' or octet_length(p_input::text)>1500
  or p_input-array['action','organizationId','groupId','submissionId','expectedRevision','sourceId','connectionId','targetVersion','confirm','previousId']<>'{}'::jsonb
  or coalesce(cmd,'') not in ('links','accept','revoke','inspect','start','decline') then raise exception 'Invalid command' using errcode='22023';end if;
 perform tw_identity.require_data_intake();
 if cmd in ('links','accept','revoke') then return tw_identity.connection_settings_v1(o,g,a,p_input);end if;
 if cmd<>'inspect' then
  if p_input->'confirm' is distinct from 'true'::jsonb then raise exception 'Confirmation required' using errcode='22023';end if;
  perform 1 from tw_identity.organizations where id=o and status='active' for update;
  if not found or not exists(select 1 from tw_billing_private.annual_term_v1(o)) then raise exception 'Unavailable' using errcode='42501';end if;
 end if;
 select * into r from tw_identity.data_submissions where id=sid and org_id=o and group_id=g and applicant_id=a and status in ('submitted','draft');
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select l.source_id into parent from tw_identity.connected_visits_v1 l join tw_identity.data_submissions s on s.id=l.source_id
  where l.child_id=sid and s.applicant_id=a and s.org_id=o;
 info:=jsonb_build_object('organizationId',o,'groupId',g,'revision',r.revision,'submissionId',sid,'parentId',parent);
 p:=tw_identity.outcome_for_v1(r);
 select * into w from tw_identity.data_case_workflow where submission_id=sid;
 allowed:=coalesce(r.status='submitted' and parent is null and p->>'next' in ('required','optional')
  and (w.decision='approved' or (w.state='closed' and w.decision is null and p->>'role'='information')),false);
 if not allowed then
  if cmd<>'inspect' then raise exception 'No continuation' using errcode='42501';end if;
  return info||jsonb_build_object('state','none');
 end if;
 select * into strict c from tw_identity.group_connections_v1 where id=(p->>'connection')::uuid and org_id=o and source_id=g;
 select name into strict target from tw_identity.groups where org_id=o and id=c.target_id;
 if cmd<>'inspect' then
  perform 1 from tw_identity.groups where org_id=o and id in (g,c.target_id) order by id for update;
  perform 1 from tw_identity.data_submissions where id=sid and revision=r.revision for update;
  if not found then raise exception 'Refresh submission' using errcode='40001';end if;
 end if;
 select * into v from tw_identity.connected_visits_v1 where source_id=sid;
 if v.child_id is not null then
  select * into strict child from tw_identity.data_submissions where id=v.child_id and applicant_id=a and org_id=o and group_id=c.target_id;
 end if;
 if v.source_id is not null and v.child_id is null then action_state:='declined';
 elsif child.status in ('draft','submitted') then action_state:=child.status;
 else
  ready:=tw_identity.connection_valid_v1(c) and tw_identity.native_applicant_eligible(o,c.target_id);
  action_state:=case when ready then 'offered' else 'waiting' end;
  if cmd<>'inspect' then
   if r.revision is distinct from (p_input->>'expectedRevision')::integer or c.id is distinct from (p_input->>'connectionId')::uuid then
    raise exception 'Refresh submission' using errcode='40001';end if;
   if child.status='discarded' and (p_input->>'previousId')::uuid is distinct from child.id then
    raise exception 'Review the discarded visit' using errcode='40001';end if;
   if cmd='decline' then
    if p->>'next'<>'optional' then raise exception 'Required visit' using errcode='42501';end if;
    child.id:=null;action_state:='declined';
   else
    if ready is not true then raise exception 'Unavailable' using errcode='42501';end if;
    -- The normal admission RPC rechecks eligibility, version, repeat policy, file destination and existing drafts.
    if exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=o and x.group_id=c.target_id and x.rule_version=c.target_version)
    then child.id:=(tw_identity.file_create_draft(o,c.target_id,c.target_version,gen_random_uuid())->>'submissionId')::uuid;
    else child.id:=(tw_identity.data_create_draft(o,c.target_id,c.target_version,gen_random_uuid())->>'submissionId')::uuid;end if;
    if child.id is null then raise exception 'Draft not confirmed' using errcode='40001';end if;
    action_state:='draft';
   end if;
   insert into tw_identity.connected_visits_v1(org_id,source_id,connection_id,child_id) values(o,sid,c.id,child.id)
    on conflict(source_id) do update set child_id=excluded.child_id,chosen_at=now();
   insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,o,'connected_visit_'||cmd,sid);
  end if;
 end if;
 if (cmd='decline' and action_state<>'declined') or (cmd='start' and action_state='declined') then
  raise exception 'Already resolved' using errcode='40001';end if;
 return info||jsonb_build_object('state',action_state,'target',target,'version',c.target_version,'connectionId',c.id,
  'required',p->>'next'='required','previousId',case when child.status='discarded' and action_state in ('offered','waiting') then child.id end,'childId',case when action_state in ('draft','submitted') then child.id end);
end $$;

create function public.tw_connected_outcomes_v1(p_input jsonb) returns jsonb language sql set search_path='' as $$
 select tw_identity.connected_outcomes_v1(p_input)
$$;
revoke all on function tw_identity.connection_valid_v1(tw_identity.group_connections_v1),
 tw_identity.outcome_for_v1(tw_identity.data_submissions),tw_identity.validate_outcome_v1(uuid,uuid,jsonb,boolean),
 tw_identity.outcome_definition_v1(),tw_identity.decision_permitted_v1(tw_identity.data_submissions,uuid,text),
 tw_identity.enforce_outcome_v1(),tw_identity.finish_information_v1(),tw_identity.check_information_outputs_v1(),
 tw_identity.connection_settings_v1(uuid,uuid,uuid,jsonb),tw_identity.connected_outcomes_v1(jsonb),public.tw_connected_outcomes_v1(jsonb)
 from public,anon,authenticated,service_role;
grant execute on function tw_identity.connected_outcomes_v1(jsonb),public.tw_connected_outcomes_v1(jsonb) to authenticated;
notify pgrst,'reload schema';
