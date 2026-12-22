-- Only in the frozen disposable clone, after file verification.
-- Keep the submitted review and receiving decision across separate sessions.
begin;
select admission_test.as_actor(1);
update tw_identity.data_intake_gate set workflow_test_erasure_enabled=true where singleton;
create table admission_test.erase_request as
 select c.org,c.g,c.visit,c.app,c.storage_id,d.id as job,admission_test.review_frozen() as review,
        to_jsonb(n) as notice
 from admission_test.file_case c
 join tw_identity.workflow_owner_deletions d on d.visit_id=c.visit
 cross join tw_identity.workflow_decision_notices n;
do $$begin
 if (select count(*) from admission_test.erase_request)<>1 then raise exception 'Expected one erasure fixture';end if;
end $$;

create function admission_test.owner_hold(action_name text) returns void language plpgsql as $$
declare r admission_test.erase_request%rowtype;vr int;rev int;
begin
 select * into strict r from admission_test.erase_request;
 select revision into strict vr from tw_identity.workflow_visits where id=r.visit;
 select max(revision) into rev from tw_identity.workflow_retention_events where visit_id=r.visit;
 perform admission_test.as_actor(1);
 perform tw_identity.workflow_retention_command(r.org,r.g,r.visit,vr,rev,action_name,'Review pending',null,gen_random_uuid(),true);
end $$;

-- Verify the blocked request before refreshing the clearance for the next pair.
create function admission_test.refresh_erasure_review(release_owner_hold boolean) returns void language plpgsql as $$
declare r admission_test.erase_request%rowtype;
begin
 select * into strict r from admission_test.erase_request;
 if exists(select 1 from tw_identity.workflow_erasure_receipts)
  or exists(select 1 from tw_identity.workflow_erasure_scope)
  or exists(select 1 from tw_identity.audit where event='workflow_test_visit_erased')
  or not exists(select 1 from tw_identity.workflow_submission_units where visit_id=r.visit and answers<>'{}'::jsonb)
  or not exists(select 1 from tw_identity.workflow_frozen_inventories where deletion_id=r.job)
 then raise exception 'Hold did not preserve the pending visit';end if;
 perform admission_test.as_actor(1);
 if release_owner_hold then perform admission_test.owner_hold('release_hold');end if;
 begin
  perform tw_identity.workflow_test_erase(r.org,r.g,r.job,r.review,true);
  raise exception 'Superseded review accepted';
 exception when insufficient_privilege then
  if sqlerrm<>'Erasure blocked' then raise;end if;
 end;
 update admission_test.erase_request set review=admission_test.review_frozen();
end $$;

create function admission_test.assert_erasure_replay() returns void language plpgsql as $$
declare r admission_test.erase_request%rowtype;actor_number int;denial text;
begin
 select * into strict r from admission_test.erase_request;
 if (select count(*) from tw_identity.workflow_erasure_receipts where deletion_id=r.job and check_id=r.review and files=1)<>1
  or (select count(*) from tw_identity.audit where event='workflow_test_visit_erased' and target_id=r.job)<>1
  or exists(select 1 from tw_identity.workflow_erasure_scope)
  or exists(select 1 from tw_identity.workflow_visits where id=r.visit)
  or exists(select 1 from tw_identity.workflow_submission_units where visit_id=r.visit)
  or tw_identity.destination_charged_bytes(r.storage_id) is distinct from 0::numeric
  or not exists(select 1 from tw_identity.workflow_applications where id=r.app)
  or (select to_jsonb(n) from tw_identity.workflow_decision_notices n) is distinct from r.notice
 then raise exception 'Concurrent erasure changed receipt, accounting or receiving decision';end if;
 -- The applicant is outside the organization. The manager belongs to
 -- the organization but cannot act as the source group owner.
 for actor_number,denial in values (2,'Access denied'),(3,'Owner access required') loop
  perform admission_test.as_actor(actor_number);
  begin
   perform tw_identity.workflow_test_erase(r.org,r.g,r.job,r.review,true);
   raise exception 'Non-owner recovered owner receipt';
  exception when insufficient_privilege then
   if sqlerrm is distinct from denial then raise;end if;
  end;
 end loop;
 perform admission_test.as_actor(1);
 begin
  perform tw_identity.workflow_test_erase(r.org,r.g,r.job,gen_random_uuid(),true);
  raise exception 'Different review recovered a receipt';
 exception when insufficient_privilege then
  if sqlerrm<>'Receipt mismatch' then raise;end if;
 end;
end $$;
commit;
