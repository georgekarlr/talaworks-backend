-- DISPOSABLE FIXTURES ONLY. Never include in the hosted migration list.
-- The only accepted principal pair belongs to the synthetic admission tests.
begin;
do $$begin
 if obj_description(to_regnamespace('auth'),'pg_namespace') is distinct from 'TalaWorks disposable authentication fixture'
  or exists(select 1 from tw_identity.workflow_visits)
 then raise exception 'Requires an empty disposable workflow fixture' using errcode='42501';end if;
end $$;
alter table tw_identity.data_intake_gate add column workflow_test_erasure_enabled boolean not null default false;

-- No applicant, answers, outcome, storage path, history text or contact details.
create table tw_identity.workflow_erasure_receipts(
 sequence bigint generated always as identity primary key,
 org_id uuid not null,group_id uuid not null,deletion_id uuid not null unique,
 check_id uuid not null,reference text not null,files integer not null check(files>=0),
 erased_at timestamptz not null default clock_timestamp()
);
-- Separate non-content reservations prevent identity reuse and old starts.
create table tw_identity.workflow_retired_objects(object_id uuid primary key);
create table tw_identity.workflow_retired_starts(marker bytea primary key);
-- Populated only inside the locked operation, never from connection settings.
create table tw_identity.workflow_erasure_scope(
 tx xid8 primary key,visit_id uuid not null,deletion_id uuid not null,application_id uuid not null
);
do $$
declare name text;
begin
 foreach name in array array['workflow_erasure_receipts','workflow_retired_objects','workflow_retired_starts','workflow_erasure_scope'] loop
  execute format('alter table tw_identity.%I enable row level security',name);
  execute format('revoke all on tw_identity.%I from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup',name);
  if name<>'workflow_erasure_scope' then
   execute format('create trigger immutable before update or delete on tw_identity.%I for each row execute function tw_identity.workflow_immutable_record()',name);
  end if;
 end loop;
end $$;

create or replace function tw_identity.workflow_already_visited(p_org uuid,p_group uuid,p_applicant uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.workflow_visits v join tw_identity.workflow_applications j on j.id=v.application_id
  where v.org_id=p_org and v.group_id=p_group and j.applicant_id=p_applicant)
 or exists(select 1 from tw_identity.workflow_retired_starts
  where marker=sha256(uuid_send(p_org)||uuid_send(p_group)||uuid_send(p_applicant)))
$$;

create function tw_identity.workflow_test_reuse_guard() returns trigger
language plpgsql security definer set search_path='' as $$
declare applicant uuid;token_marker bytea;
begin
 if tg_table_name='workflow_visits' then
  select applicant_id into strict applicant from tw_identity.workflow_applications where id=new.application_id;
  token_marker:=sha256(uuid_send(new.org_id)||uuid_send(new.group_id)||uuid_send(applicant));
 elsif tg_table_name='workflow_applications' then
  token_marker:=sha256(uuid_send(new.org_id)||uuid_send(new.applicant_id)||uuid_send(new.creation_key));
 else
  if exists(select 1 from tw_identity.workflow_retired_objects where object_id=new.object_id)
  then raise exception 'Retired object' using errcode='40001';end if;
  return new;
 end if;
 if exists(select 1 from tw_identity.workflow_retired_starts t where t.marker=token_marker)
 then raise exception 'Retired application' using errcode='40001';end if;
 return new;
end $$;
create trigger retired_start before insert on tw_identity.workflow_applications for each row execute function tw_identity.workflow_test_reuse_guard();
create trigger retired_visit before insert on tw_identity.workflow_visits for each row execute function tw_identity.workflow_test_reuse_guard();
create trigger retired_object before insert or update of object_id on tw_identity.workflow_attachment_reservations for each row execute function tw_identity.workflow_test_reuse_guard();
create trigger retired_object before insert or update of object_id on tw_identity.attachment_reservations for each row execute function tw_identity.workflow_test_reuse_guard();
create trigger retired_object before insert or update of object_id on tw_identity.approval_output_reservations for each row execute function tw_identity.workflow_test_reuse_guard();

-- Keep all existing update/insert rules. Only the exact fixture row owned by
-- the current visit may be deleted while its transaction holds the scope.
create function tw_identity.workflow_test_delete_guard() returns trigger
language plpgsql security definer set search_path='' as $$
declare scope tw_identity.workflow_erasure_scope%rowtype;allowed boolean;
begin
 if tg_op<>'DELETE' then raise exception 'Workflow record immutable' using errcode='42501';end if;
 select * into scope from tw_identity.workflow_erasure_scope where tx=pg_current_xact_id();
 if not found then raise exception 'Dedicated deletion required' using errcode='42501';end if;
 case tg_argv[0]
  when 'visit' then allowed:=old.visit_id=scope.visit_id;
  when 'root' then allowed:=old.id=scope.visit_id;
  when 'application' then allowed:=old.id=scope.application_id;
  when 'inventory' then allowed:=old.deletion_id=scope.deletion_id;
  when 'notice' then allowed:=exists(select 1 from tw_identity.workflow_decision_notices where id=old.notice_id and visit_id=scope.visit_id);
  when 'link' then allowed:=exists(select 1 from tw_identity.workflow_status_links where id=old.link_id and visit_id=scope.visit_id);
  when 'reservation' then allowed:=exists(select 1 from tw_identity.workflow_attachment_reservations where id=old.reservation_id and visit_id=scope.visit_id);
  else allowed:=false;
 end case;
 if allowed is not true then raise exception 'Wrong erasure scope' using errcode='42501';end if;
 return old;
end $$;

create or replace trigger workflow_visit_guard before update on tw_identity.workflow_visits
 for each row execute function tw_identity.workflow_guard_visit();
create or replace trigger workflow_attachment_ownership_guard before insert or update on tw_identity.workflow_attachment_reservations
 for each row execute function tw_identity.workflow_attachment_ownership_guard();
create trigger dedicated_delete before delete on tw_identity.workflow_visits for each row execute function tw_identity.workflow_test_delete_guard('root');
create trigger dedicated_delete before delete on tw_identity.workflow_applications for each row execute function tw_identity.workflow_test_delete_guard('application');
create trigger dedicated_delete before delete on tw_identity.workflow_attachment_reservations for each row execute function tw_identity.workflow_test_delete_guard('visit');
create trigger dedicated_delete before delete on tw_identity.workflow_step_instances for each row execute function tw_identity.workflow_test_delete_guard('visit');
create trigger dedicated_delete before delete on tw_identity.workflow_submission_units for each row execute function tw_identity.workflow_test_delete_guard('visit');

do $$
declare t record;
begin
 for t in select * from (values
  ('retirement','file_retirements','reservation'),('release','file_releases','reservation'),
  ('attachment_receipt','attachment_reservation_receipts','reservation'),('frozen_inventory','frozen_inventories','inventory'),
  ('notice','decision_notices','visit'),('read','decision_reads','notice'),('chat','chat_entries','visit'),
  ('deletion','owner_deletions','visit'),('frozen_absence','frozen_absences','reservation'),
  ('retention_event','retention_events','visit'),('retention_check','retention_checks','visit'),
  ('status_link','status_links','visit'),('status_revocation','status_revocations','link'),
  ('optional_closure','optional_closures','visit'),('transition_receipt','transition_receipts','visit'),
  ('absence','file_absences','reservation'),('upload_claim','upload_claims','reservation'),
  ('stored_file','stored_files','reservation'),('verified_file','verified_files','reservation')
 ) x(guard,relation,scope) loop
  execute format('create or replace trigger %I before update or delete on tw_identity.%I for each row execute function tw_identity.workflow_test_delete_guard(%L)',
   'workflow_'||t.guard||'_immutable','workflow_'||t.relation,t.scope);
 end loop;
end $$;
-- No provider access. Require a separate, newer review after the inventory
-- and serialize against holds, transfers and owner changes.
create function tw_identity.workflow_test_erase(p_org uuid,p_group uuid,p_deletion uuid,p_check uuid,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 a uuid;d tw_identity.workflow_owner_deletions%rowtype;v tw_identity.workflow_visits%rowtype;
 app tw_identity.workflow_applications%rowtype;proof tw_identity.workflow_frozen_inventories%rowtype;
 receipt tw_identity.workflow_erasure_receipts%rowtype;item jsonb;rid uuid[];name text;remaining integer;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_test_erasure_enabled
  and workflow_frozen_cleanup_enabled and workflow_instances_enabled and workflow_owner_deletion_enabled for share;
 if not found or p_confirm is distinct from true or p_check is null or not tw_identity.workflow_files_enabled()
 then raise exception 'Erasure unavailable' using errcode='42501';end if;
 a:=tw_identity.workflow_retention_owner(p_org,p_group);
 if a is distinct from '00000000-0000-4000-8000-000000000001'::uuid
  or not exists(select 1 from auth.users where id=a and email='workflow1@example.invalid')
 then raise exception 'Fixture owner required' using errcode='42501';end if;
 select * into receipt from tw_identity.workflow_erasure_receipts where deletion_id=p_deletion;
 if found then
  if (receipt.org_id,receipt.group_id,receipt.check_id) is distinct from (p_org,p_group,p_check)
  then raise exception 'Receipt mismatch' using errcode='42501';end if;
 else
  select j.* into app from tw_identity.workflow_applications j
   join tw_identity.workflow_visits x on x.application_id=j.id
   join tw_identity.workflow_owner_deletions y on y.visit_id=x.id
   where y.id=p_deletion and y.org_id=p_org and y.group_id=p_group and y.requested_by=a
    and j.applicant_id='00000000-0000-4000-8000-000000000002'
    and exists(select 1 from auth.users where id=j.applicant_id and email='workflow2@example.invalid')
   for update of j;
  if not found then raise exception 'Fixture unavailable' using errcode='42501';end if;
  d:=tw_identity.workflow_frozen_context(p_deletion);
  select * into strict v from tw_identity.workflow_visits where id=d.visit_id and application_id=app.id;
  select * into proof from tw_identity.workflow_frozen_inventories where deletion_id=d.id;
  if not found or proof.verified_by<>a or not exists(
   select 1 from tw_identity.workflow_retention_checks c where c.id=p_check and c.visit_id=v.id
    and c.checked_at>proof.verified_at and c.id<>proof.check_id)
  then raise exception 'Post-verification review required' using errcode='42501';end if;
  select coalesce(array_agg(reservation_id),'{}'),count(*) filter(where proven is not true)
   into rid,remaining from tw_identity.workflow_disposal_evidence where visit_id=v.id;
  item:=tw_identity.workflow_retention_item(v);
  if remaining<>0 or (item->>'checkId')::uuid is distinct from p_check or
   item->'blockers' is distinct from '["deletion_pending"]'::jsonb or
   (item->>'chargedBytes')::bigint<>0 or (item->>'fileCount')::int<>0 or
   proof.verified_files<>(select count(*) from tw_identity.workflow_disposal_evidence where visit_id=v.id and kind<>'cancelled')
  then raise exception 'Erasure blocked' using errcode='42501';end if;

  insert into tw_identity.workflow_erasure_scope values(pg_current_xact_id(),v.id,d.id,app.id);
  insert into tw_identity.workflow_retired_objects select object_id from tw_identity.workflow_attachment_reservations where visit_id=v.id;
  insert into tw_identity.workflow_retired_starts values(sha256(uuid_send(p_org)||uuid_send(p_group)||uuid_send(app.applicant_id)));

  delete from tw_identity.workflow_status_revocations where link_id in (select id from tw_identity.workflow_status_links where visit_id=v.id);
  delete from tw_identity.workflow_status_links where visit_id=v.id;
  delete from tw_identity.workflow_decision_reads where notice_id in (select id from tw_identity.workflow_decision_notices where visit_id=v.id);
  delete from tw_identity.workflow_decision_notices where visit_id=v.id;
  delete from tw_identity.workflow_transition_receipts where visit_id=v.id;
  delete from tw_identity.workflow_optional_closures where visit_id=v.id;
  delete from tw_identity.workflow_chat_entries where visit_id=v.id;
  foreach name in array array['frozen_absences','file_absences','file_releases','file_retirements',
    'verified_files','stored_files','upload_claims','attachment_reservation_receipts'] loop
   execute format('delete from tw_identity.%I where reservation_id=any($1)','workflow_'||name) using rid;
  end loop;
  delete from tw_identity.workflow_attachment_reservations where visit_id=v.id;
  delete from tw_identity.workflow_submission_units where visit_id=v.id;
  delete from tw_identity.workflow_step_instances where visit_id=v.id;
  delete from tw_identity.workflow_frozen_inventories where deletion_id=d.id;
  -- Checks and actions reference each other. Delete them in one statement
  -- with foreign keys still enforced.
  with cleared as (delete from tw_identity.workflow_retention_checks where visit_id=v.id returning id)
  delete from tw_identity.workflow_retention_events where visit_id=v.id;
  delete from tw_identity.workflow_owner_deletions where id=d.id;
  delete from tw_identity.workflow_visits where id=v.id;
  if not found then raise exception 'Erasure incomplete';end if;
  if not exists(select 1 from tw_identity.workflow_visits where application_id=app.id) then
   insert into tw_identity.workflow_retired_starts values(sha256(uuid_send(p_org)||uuid_send(app.applicant_id)||uuid_send(app.creation_key)));
   delete from tw_identity.workflow_applications where id=app.id;
   if not found then raise exception 'Application retained unexpectedly';end if;
  end if;
  delete from tw_identity.workflow_erasure_scope where tx=pg_current_xact_id();
  insert into tw_identity.workflow_erasure_receipts(org_id,group_id,deletion_id,check_id,reference,files)
   values(p_org,p_group,d.id,p_check,item->>'reference',proof.verified_files) returning * into receipt;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'workflow_test_visit_erased',d.id);
 end if;
 return jsonb_build_object('reference',receipt.reference,'files',receipt.files,'erasedAt',receipt.erased_at);
end $$;

-- Owner-facing receipts are read-only. No browser command can start erasure.
create function tw_identity.workflow_erasure_page(p_org uuid,p_group uuid,p_before bigint,p_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r tw_identity.workflow_erasure_receipts%rowtype;items jsonb:='[]';last_seq bigint;more boolean:=false;
begin
 perform tw_identity.workflow_retention_owner(p_org,p_group);
 if p_limit is null or p_limit not between 1 and 10 or p_before<=0
 then raise exception 'Invalid receipt page' using errcode='22023';end if;
 for r in select * from tw_identity.workflow_erasure_receipts where org_id=p_org and group_id=p_group
  and (p_before is null or sequence<p_before) order by sequence desc limit p_limit+1 loop
  if jsonb_array_length(items)=p_limit then more:=true;exit;end if;
  last_seq:=r.sequence;
  items:=items||jsonb_build_array(jsonb_build_object('reference',r.reference,'files',r.files,'erasedAt',r.erased_at));
 end loop;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'items',items,'nextBefore',case when more then last_seq end);
end $$;
revoke all on function tw_identity.workflow_test_reuse_guard(),tw_identity.workflow_test_delete_guard(),
 tw_identity.workflow_test_erase(uuid,uuid,uuid,uuid,boolean),tw_identity.workflow_erasure_page(uuid,uuid,bigint,integer)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
