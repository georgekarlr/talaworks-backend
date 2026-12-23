-- Apply after output visibility and output commands. Existing
-- published rules and releases retain their original behavior.
begin;
set local lock_timeout='3s';
set local statement_timeout='30s';
alter table tw_identity.approval_output_rule_versions
 add column require_acknowledgment boolean not null default false,
 add constraint acknowledgment_requires_output check (not require_acknowledgment or policy<>'status_only');

create table tw_identity.output_receipts(
 submission_id uuid primary key references tw_identity.approval_output_releases(submission_id),
 release_id uuid not null unique default gen_random_uuid(),
 document_count bigint not null check (document_count between 1 and 9007199254740991),
 acknowledged_at timestamptz
);
alter table tw_identity.output_receipts enable row level security;
revoke all on tw_identity.output_receipts from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

-- Pin the opt-in at release. An optional release without documents has
-- nothing to acknowledge. Failed approvals roll back the receipt too.
create function tw_identity.capture_output_receipt() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from tw_identity.data_submissions s
  join tw_identity.approval_output_rule_versions v on v.org_id=s.org_id and v.group_id=s.group_id and v.rule_version=s.rule_version
  where s.id=new.submission_id and v.require_acknowledgment) then
  -- Capture the size of the approved set before later access changes can hide rows.
  insert into tw_identity.output_receipts(submission_id,document_count)
  select new.submission_id,count(*) from tw_identity.approval_output_reservations r
   where r.draft_id=new.draft_id and r.committed_at is not null and r.attachment_id is not null
    and r.cleanup_key is null and r.released_at is null
   having count(*)>0;
 end if;
 return new;
end $$;
create trigger capture_output_receipt after insert on tw_identity.approval_output_releases
 for each row execute function tw_identity.capture_output_receipt();

create function tw_identity.guard_output_closure() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.state='closed' and exists(select 1 from tw_identity.output_receipts
   where submission_id=new.submission_id and acknowledged_at is null) then
  raise exception 'Applicant acknowledgment pending' using errcode='40001';
 end if;
 return new;
end $$;
create trigger guard_output_closure before insert or update on tw_identity.data_case_workflow
 for each row execute function tw_identity.guard_output_closure();

-- Retain the original shape unless this release explicitly requires acknowledgment.
create or replace function tw_identity.data_case_state(p_id uuid) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('state',coalesce(w.state,'received'),'decision',w.decision,'closedAt',w.closed_at,'history',tw_identity.data_case_public_history(p_id))
 || case when r.release_id is not null and w.decision='approved' then
    jsonb_build_object('outputReceipt',jsonb_build_object('releaseId',r.release_id,'documentCount',r.document_count,'acknowledgedAt',r.acknowledged_at))
    else '{}'::jsonb end
 from (select 1) seed left join tw_identity.data_case_workflow w on w.submission_id=p_id
 left join tw_identity.output_receipts r on r.submission_id=w.submission_id
$$;

create function tw_identity.acknowledge_output(p_id uuid,p_release uuid,p_receipt uuid,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); s tw_identity.data_submissions%rowtype; r tw_identity.output_receipts%rowtype;
begin
 perform tw_identity.require_data_processing();
 if p_confirm is distinct from true or a is null or p_receipt is null then raise exception 'Confirmation required' using errcode='22023';end if;
 select * into s from tw_identity.data_submissions where id=p_id and applicant_id=a and receipt_id=p_receipt and status='submitted' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into r from tw_identity.output_receipts where submission_id=s.id and release_id=p_release for update;
 if not found or not exists(select 1 from tw_identity.data_case_workflow where submission_id=s.id and decision='approved' and state in ('approved','closed')) then
  raise exception 'Release unavailable' using errcode='42501';
 end if;
 if r.acknowledged_at is null then
  perform tw_identity.released_output_scope(s.id);
  -- The same released rows and availability predicate back both list APIs.
  -- Replays of a recorded receipt remain read-only even if availability changes.
  if not exists(
   select 1 from tw_identity.released_output_rows(s.id) doc
   having count(*)=r.document_count and count(distinct doc.attachment_id)=r.document_count
    and bool_and(tw_identity.runtime_destination_registered(doc.destination_id) is true)
  ) then raise exception 'Release unavailable' using errcode='42501';end if;
  update tw_identity.output_receipts set acknowledged_at=clock_timestamp() where submission_id=s.id;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,s.org_id,'output_acknowledged',s.id);
 end if;
 return tw_identity.data_my_history(s.id);
end $$;
create function public.tw_d2_acknowledge_output(p_id uuid,p_release uuid,p_receipt uuid,p_confirm boolean) returns jsonb
language sql security invoker set search_path='' as $$select tw_identity.acknowledge_output(p_id,p_release,p_receipt,p_confirm)$$;
revoke all on function tw_identity.capture_output_receipt(),tw_identity.guard_output_closure(),
 tw_identity.acknowledge_output(uuid,uuid,uuid,boolean),public.tw_d2_acknowledge_output(uuid,uuid,uuid,boolean)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
do $guard$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.output_receipts from service_role';
  execute 'revoke all on function tw_identity.capture_output_receipt(),tw_identity.guard_output_closure(),tw_identity.acknowledge_output(uuid,uuid,uuid,boolean),public.tw_d2_acknowledge_output(uuid,uuid,uuid,boolean) from service_role';
 end if;
end $guard$;
grant execute on function tw_identity.acknowledge_output(uuid,uuid,uuid,boolean),public.tw_d2_acknowledge_output(uuid,uuid,uuid,boolean) to authenticated;
-- An unexpected default grant must abort installation before the public
-- endpoint or receipt triggers become visible to other transactions.
do $receipt_acl$
declare
 confirmers oid[]:=array[
  'tw_identity.acknowledge_output(uuid,uuid,uuid,boolean)'::regprocedure::oid,
  'public.tw_d2_acknowledge_output(uuid,uuid,uuid,boolean)'::regprocedure::oid
 ];
 triggers oid[]:=array[
  'tw_identity.capture_output_receipt()'::regprocedure::oid,
  'tw_identity.guard_output_closure()'::regprocedure::oid
 ];
begin
 if exists(
  select 1 from pg_catalog.pg_proc p
  cross join lateral pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
  where p.oid=any(confirmers||triggers) and a.grantee<>p.proowner
   and (p.oid=any(triggers) or a.grantee<>'authenticated'::regrole or a.is_grantable)
 ) or exists(
  select 1 from pg_catalog.pg_class c
  cross join lateral pg_catalog.aclexplode(coalesce(c.relacl,pg_catalog.acldefault('r',c.relowner))) a
  where c.oid='tw_identity.output_receipts'::regclass and a.grantee<>c.relowner
 ) then
  raise exception 'Unexpected receipt privilege';
 end if;
end $receipt_acl$;
commit;
