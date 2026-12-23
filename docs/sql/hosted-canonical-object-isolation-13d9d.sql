-- 13D9D: inert identity-registry extension; NOT an executable migration.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9D draft: reviewed canonical cutover and historical object inventory required';
end $interlock$;
-- Execute only as part of reviewed migration with all writers stopped.
-- Access-exclusive locks cover backfill and trigger installation, not
-- existing external provider writes. Old credentials/versions must be
-- separately fenced before a future cutover.
lock table tw_identity.attachment_reservations,tw_identity.approval_output_reservations in access exclusive mode;
create table tw_identity.storage_object_identity_v2 (
 object_id uuid primary key,
 reservation_kind text not null check(reservation_kind in ('applicant','output')),
 reservation_id uuid not null,
 destination_id uuid not null references tw_identity.attachment_destinations(id),
 unique(reservation_kind,reservation_id)
);
alter table tw_identity.storage_object_identity_v2 enable row level security;
-- Include released reservations. Collision aborts; no conflict adoption,
-- auto-repair or reuse. Validate historical multipart/provider inventory
-- independently before execution; rows already deleted are not covered.
insert into tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id)
 select object_id,'applicant',id,destination_id from tw_identity.attachment_reservations
 union all
 select object_id,'output',id,destination_id from tw_identity.approval_output_reservations;
create function tw_identity.storage_register_object_v2() returns trigger
 language plpgsql security definer set search_path='' as $f$
declare k text;
begin
 if tg_table_schema<>'tw_identity' then raise exception 'Object registry denied' using errcode='42501';end if;
 if tg_table_name='attachment_reservations' then k:='applicant';
 elsif tg_table_name='approval_output_reservations' then k:='output';
 else raise exception 'Object registry denied' using errcode='42501';end if;
 if tg_op='UPDATE' then
  if (new.id,new.object_id,new.destination_id) is distinct from (old.id,old.object_id,old.destination_id) then
   raise exception 'Object identity immutable' using errcode='40001';
  end if;
 elsif tg_op='INSERT' then
  insert into tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id)
   values(new.object_id,k,new.id,new.destination_id);
 else raise exception 'Object registry denied' using errcode='42501';end if;
 return new;
end $f$;
-- AFTER INSERT: an unsuccessful ON CONFLICT DO NOTHING must not allocate
-- an orphan identity. An actual registry collision aborts the transaction.
create trigger storage_applicant_object_insert_v2 after insert on tw_identity.attachment_reservations
 for each row execute function tw_identity.storage_register_object_v2();
create trigger storage_output_object_insert_v2 after insert on tw_identity.approval_output_reservations
 for each row execute function tw_identity.storage_register_object_v2();
create trigger storage_applicant_object_immutable_v2 before update on tw_identity.attachment_reservations
 for each row execute function tw_identity.storage_register_object_v2();
create trigger storage_output_object_immutable_v2 before update on tw_identity.approval_output_reservations
 for each row execute function tw_identity.storage_register_object_v2();
-- Bind v2 ledger to registry. Composite FK ensures same opaque identity,
-- family, reservation and destination, not just a matching UUID.
alter table tw_identity.storage_object_identity_v2 add unique(object_id,reservation_kind,reservation_id,destination_id);
alter table tw_identity.storage_attempts_v2 add column reservation_kind text generated always as
 (case when applicant_reservation_id is not null then 'applicant' else 'output' end) stored;
alter table tw_identity.storage_attempts_v2 add column reservation_key uuid generated always as
 (coalesce(applicant_reservation_id,output_reservation_id)) stored;
alter table tw_identity.storage_attempts_v2 add constraint storage_attempt_object_identity_v2
 foreign key(object_id,reservation_kind,reservation_key,destination_id)
 references tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id);
revoke all on tw_identity.storage_object_identity_v2 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
revoke all on function tw_identity.storage_register_object_v2() from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No identity deletion, registry reset, feature flags or role grants.
-- Review dedicated trigger owner, inherited grants, RLS and no alternate
-- writers. This does not physically fence B2 or old runtime credentials.
rollback;
