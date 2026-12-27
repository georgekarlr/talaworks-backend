-- Run as a restricted operator. No live restore or customer payload leaves this transaction.
-- Bound the drill to small datasets. Use the provider's isolated restore for larger archives.
begin isolation level repeatable read;
set local statement_timeout='30s';
create temporary table drill_log(source_relation text, records bigint, restored boolean) on commit drop;
create temporary table sealed_snapshot(source_relation text primary key, archive bytea) on commit drop;
create temporary table object_fixture(id uuid, content bytea, expected bytea) on commit drop;
with sample as (select extensions.gen_random_bytes(512) bytes)
insert into object_fixture select gen_random_uuid(), bytes, sha256(bytes) from sample;
do $drill$
declare
 rel regclass; name text; target text; secret text:=encode(extensions.gen_random_bytes(32),'hex');
 snapshot jsonb; archive bytea; ok boolean; idx int:=0;
begin
 foreach name in array array[
  'tw_billing_private.storage_terms_v1',
  'tw_billing_private.organization_invoices',
  'tw_billing_private.manual_subscriptions_v1',
  'tw_billing_private.organization_payment_receipts',
  'tw_attachment_http_private.owner_files_v1',
  'tw_identity.attachment_reservations',
  'tw_identity.committed_attachments',
  'tw_terms_v2.targets',
  'tw_terms_v2.periods',
  'tw_terms_v2.reminders',
  'tw_terms_v2.lifecycle_state',
  'tw_terms_v2.incidents',
  'tw_terms_v2.keep_choices',
  'tw_terms_v2.notice_attempts',
  'tw_terms_v2.notice_consent', 'pg_temp.object_fixture'
 ] loop
  rel:=name::regclass;
  if pg_total_relation_size(rel)>33554432 then raise exception 'Large archive requires isolated provider recovery';end if;
  idx:=idx+1;target:='isolated_'||idx;
  execute format('select coalesce(jsonb_agg(to_jsonb(r)),''[]'') from %s r',rel) into snapshot;
  insert into sealed_snapshot values(name,extensions.pgp_sym_encrypt(snapshot::text,secret,'cipher-algo=aes256,compress-algo=1'));
  snapshot:=null;
  select a.archive into strict archive from sealed_snapshot a where a.source_relation=name;
  execute format('create temporary table %I on commit drop as select * from %s with no data',target,rel);
  execute format('insert into pg_temp.%I select * from jsonb_populate_recordset(null::%s,extensions.pgp_sym_decrypt($1,$2)::jsonb)',target,rel) using archive,secret;
  execute format('with live as (select to_jsonb(t) v from %s t), recovered as (select to_jsonb(t) v from pg_temp.%I t)
    select not exists((select * from live except all select * from recovered) union all (select * from recovered except all select * from live))',rel,target) into ok;
  if ok is distinct from true then raise exception 'Restore content mismatch on %',name; end if;
  if name='pg_temp.object_fixture' then
   execute format('select bool_and(sha256(content)=expected) from pg_temp.%I',target) into ok;
   if ok is distinct from true then raise exception 'Object checksum mismatch';end if;
  end if;
  execute format('insert into drill_log select $1,count(*),true from pg_temp.%I',target) using name;
 end loop;
end $drill$;
select count(*)-1 relations,sum(records)-1 restored_rows,bool_and(restored) matched from drill_log;
rollback;
