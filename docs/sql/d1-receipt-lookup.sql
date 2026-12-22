-- Install after D1 processing. This read uses the unique receipt index.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';

create function tw_identity.data_receipt_lookup(p_receipt uuid,p_org uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); target jsonb;
begin
 if p_org is null then
  perform tw_identity.require_data_intake();
 else
  perform tw_identity.require_data_processing();
 end if;

 -- Keep absent and inaccessible receipts indistinguishable. Applicant scope
 -- is account-wide. Staff scope follows the Received list's explicit grants.
 select jsonb_build_object('receiptId',r.receipt_id,'submissionId',r.id,
    'organizationId',r.org_id,'groupId',r.group_id) into target
 from tw_identity.data_submissions r
 where r.receipt_id=p_receipt and r.status='submitted' and (
  (p_org is null and r.applicant_id=a)
  or (p_org is not null and r.org_id=p_org and tw_identity.member_of(p_org,a) is true and exists(
   select 1 from tw_identity.groups g
   join tw_identity.group_grants x on x.org_id=g.org_id and x.group_id=g.id and x.principal_id=a
   where g.org_id=r.org_id and g.id=r.group_id and (x.preset='Owner')=(g.owner_id=a)
  ))
 );
 return jsonb_build_object('match',target);
end $$;

create function public.tw_d1_receipt_lookup(p_receipt uuid,p_org uuid) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.data_receipt_lookup(p_receipt,p_org)
$$;
revoke all on function tw_identity.data_receipt_lookup(uuid,uuid),
 public.tw_d1_receipt_lookup(uuid,uuid) from public,anon,authenticated;
do $$begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.data_receipt_lookup(uuid,uuid),
   public.tw_d1_receipt_lookup(uuid,uuid) from service_role';
 end if;
end $$;
grant execute on function tw_identity.data_receipt_lookup(uuid,uuid),
 public.tw_d1_receipt_lookup(uuid,uuid) to authenticated;
commit;
