-- Isolated approval fixture. Use the same commands in the ordered and
-- independent-session runners. Only the latter proves lock contention.
update tw_identity.data_intake_gate set workflow_status_sharing_enabled=true where singleton;
insert into tw_identity.workflow_status_policies select org_id,group_id,version from tw_identity.workflow_visits;
do $$
declare v tw_identity.workflow_visits%rowtype;
begin
 select * into strict v from tw_identity.workflow_visits;
 perform admission_test.as_actor(1);
 perform tw_identity.workflow_retention_command(v.org_id,v.group_id,v.id,8,0,'archive','Closed',null,gen_random_uuid(),true);
 insert into tw_identity.workflow_retention_checks(visit_id,revision,visit_revision,valid_until,retain_until,external_hold,active_links,shared_references,unsettled)
 values(v.id,1,8,clock_timestamp()+interval '1 hour',now(),false,0,0,false);
end $$;

create function admission_test.sharing_race(pair int,second_writer boolean) returns void language plpgsql as $$
declare v tw_identity.workflow_visits%rowtype;n tw_identity.workflow_decision_notices%rowtype;
 k uuid;link uuid;expected text;cmd text;
begin
 select * into strict v from tw_identity.workflow_visits;
 select * into strict n from tw_identity.workflow_decision_notices;
 select id into strict k from tw_identity.workflow_retention_checks where visit_id=v.id;
 select a.command,a.denial into strict cmd,expected from (values
  (1,false,'create-a',null),(1,true,'create-b','Link unavailable'),
  (2,false,'revoke-a',null),(2,true,'read-revoked',null),
  (3,false,'create-c',null),(3,true,'freeze','Retention action blocked'),
  (4,false,'revoke-c',null),(4,true,'read-revoked',null),
  (5,false,'freeze',null),(5,true,'create-d','Workflow visit unavailable'),
  (6,false,'freeze',null),(6,true,'freeze',null)
 ) a(i,follower,command,denial) where a.i=pair and a.follower=second_writer;
 begin
  if cmd='freeze' then
   perform admission_test.as_actor(1);
   perform tw_identity.workflow_retention_command(v.org_id,v.group_id,v.id,8,1,'request_deletion','Reviewed',k,
    '90000000-0000-4000-8000-000000000001',true);
  elsif cmd='read-revoked' then
   perform set_config('request.jwt.claims','{}',true);
   if tw_identity.workflow_shared_status(repeat(case pair when 2 then 'a' else 'c' end,64)) is not null then raise exception 'Revoked response visible';end if;
  else
   perform admission_test.as_actor(2);
   if cmd like 'revoke-%' then
    select id into strict link from tw_identity.workflow_status_links where token_digest=repeat(right(cmd,1),64);
    perform tw_identity.workflow_status_share(v.org_id,v.group_id,v.application_id,v.id,n.id,'revoke',null,link,true);
   else
    perform tw_identity.workflow_status_share(v.org_id,v.group_id,v.application_id,v.id,n.id,'create',repeat(right(cmd,1),64),null,true);
   end if;
  end if;
  if expected is not null then raise exception 'Unexpected success for %',cmd;end if;
 exception when insufficient_privilege then
  if sqlerrm is distinct from expected then raise;end if;
 end;
 if pair=6 and second_writer and (
   (select count(*) from tw_identity.workflow_status_links)<>2 or
   (select count(*) from tw_identity.workflow_status_revocations)<>2 or
   (select count(*) from tw_identity.workflow_owner_deletions)<>1 or
   (select count(*) from tw_identity.audit where event='workflow_retention_request_deletion')<>1 or
   (select count(*) from tw_identity.audit where event='workflow_owner_deletion_requested')<>1)
 then raise exception 'Sharing race effects';end if;
end $$;
