-- Existing verified packages and manual terms stay intact. Independent periods layer on top.
create function tw_terms_v2.units(org uuid, at_time timestamptz)
returns table(target text, sku text, bytes bigint, since timestamptz, through_at timestamptz)
language sql stable set search_path='' as $$
 with raw as (
  select * from tw_terms_v2.legacy_units(org,at_time)
  union all
  select t.target_id,t.sku,t.unit_bytes,p.starts_at,p.ends_at
  from tw_terms_v2.targets t join tw_terms_v2.periods p using(scope_id,target_id)
  where t.scope_id=org and p.paid_at<=at_time
 ), grouped as (
  select target_id,sku,unit_bytes,range_agg(tstzrange(starts_at,ends_at,'[)')) spans
  from raw group by 1,2,3
 )
 select distinct on (target_id) target_id,sku,unit_bytes,lower(r),upper(r)
 from grouped cross join lateral unnest(spans) r where lower(r)<=at_time
 order by target_id,upper(r) desc
$$;
revoke all on function tw_terms_v2.units from public,anon,authenticated,service_role;

-- All access, roster and capacity consumers see the same effective view.
create or replace function tw_billing_private.storage_capacity_v1(p_org uuid,p_at timestamptz)
returns table(ends_at timestamptz, staff_seats integer, base_db integer, extra_db integer, extra_tb integer)
language sql stable set search_path='' as $$
 select max(u.through_at) filter(where u.sku='TW_ANNUAL'),
 count(*) filter(where u.sku='TW_STAFF')::int,q.additional_gb,
 count(*) filter(where u.sku='TW_DATABASE')::int,count(*) filter(where u.sku='TW_STORAGE')::int
 from tw_terms_v2.units(p_org,p_at) u
 join tw_identity.organization_database_quota_v1 q on q.org_id=p_org
 where u.through_at>p_at
 group by q.additional_gb having bool_or(u.sku='TW_ANNUAL')
$$;

create function tw_terms_v2.plan(org uuid, stamp timestamptz, selection jsonb)
returns jsonb language plpgsql stable set search_path='' as $$
declare product text:=selection->>'sku'; chosen text:=selection->'targets'->>0;
 current_unit record; span record; base_active boolean;
begin
 if product not in ('TW_ANNUAL','TW_STAFF','TW_DATABASE','TW_STORAGE') or product is null
  or selection->>'app' is distinct from 'talaworks' or selection->>'version' is distinct from '2'
  or selection->>'quantity' is distinct from '1' or coalesce(selection->>'action','') not in ('new','extend')
  or jsonb_typeof(selection->'targets') is distinct from 'array'
  or jsonb_array_length(selection->'targets')<>(case when selection->>'action'='new' then 0 else 1 end)
 then raise exception 'Invalid selection'; end if;
 select exists(select from tw_terms_v2.units(org,stamp) where sku='TW_ANNUAL' and through_at>stamp) into base_active;
 if product='TW_STAFF' and not base_active then raise exception 'Renew organization first'; end if;
 if product='TW_STORAGE' and exists(select from tw_identity.organization_database_quota_v1 q where q.org_id=org and q.policy_mode='data_only')
 then raise exception 'File storage unavailable'; end if;
 if product='TW_ANNUAL' and ((base_active and chosen is distinct from 'base') or (chosen is not null and chosen<>'base'))
 then raise exception 'Select organization extension'; end if;
 select * into current_unit from tw_terms_v2.units(org,stamp) u where u.target=chosen and u.sku=product;
 if selection->>'action'='extend' and not found then raise exception 'Target unavailable'; end if;
 select * into strict span from tw_terms_v2.preview_period(stamp,current_unit.through_at,
  (selection->>'years')::int,(selection->>'maxYears')::int,(selection->>'coverageYears')::int,
  (current_unit.since at time zone 'Asia/Manila')::date);
 return jsonb_build_object('starts',span.starts_at,'ends',span.ends_at,'through',current_unit.through_at);
end $$;
revoke all on function tw_terms_v2.plan from public,anon,authenticated,service_role;

create table tw_terms_v2.receipts(
 order_id uuid primary key, scope_id uuid not null references tw_identity.organizations(id),
 payment text unique not null, evidence jsonb not null, recorded_at timestamptz not null default now()
);
alter table tw_terms_v2.receipts enable row level security;
revoke all on tw_terms_v2.receipts from public,anon,authenticated,service_role;

-- Only the existing TalaWorks Worker can invoke this operation. There is no public payment assertion.
create function public.tw_renewal_v2(p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare token text:=current_setting('request.headers',true)::jsonb->>'x-tw-collection';
 org uuid:=(p->>'organization_id')::uuid; actor uuid:=(p->>'account_id')::uuid;
 item jsonb:=p->'plan'; product text:=item->>'sku'; at_time timestamptz:=statement_timestamp();
 oid uuid; paid timestamptz; target_key text; span jsonb; prior jsonb; evidence jsonb:=p-'event';
begin
 if token is null or length(token)<>64 or not exists(select from tw_collection.verifier
    where fingerprint=sha256(convert_to(token,'UTF8'))) then raise insufficient_privilege; end if;
 perform 1 from tw_identity.organizations o join tw_identity.memberships m
 on m.org_id=o.id and m.principal_id=o.owner_id and m.status='active'
 where o.id=org and o.status='active' and o.owner_id=actor for update of o,m;
 if not found then raise insufficient_privilege; end if;
 if p->>'action'='list' then
  return jsonb_build_object('units',coalesce((select jsonb_agg(to_jsonb(u) order by sku,through_at,target)
    from tw_terms_v2.units(org,at_time) u),'[]'::jsonb),
    'history',coalesce((select jsonb_agg(to_jsonb(h)) from
     (select t.sku,r.target_id,r.starts_at,r.ends_at,r.paid_at,r.years,r.action,r.order_ref
      from tw_terms_v2.periods r join tw_terms_v2.targets t using(scope_id,target_id)
      where r.scope_id=org order by r.paid_at desc limit 50) h),'[]'::jsonb));
 end if;
 if p->>'action'='preview' then return tw_terms_v2.plan(org,at_time,item); end if;
 if p->>'action' is distinct from 'settle' or coalesce(p->>'payment','') !~ '^pay_[a-zA-Z0-9_-]+$'
    or coalesce(p->>'intent','') !~ '^pi_[a-zA-Z0-9_-]+$'
    or p->>'amount' is distinct from item->>'totalMinor' or (p->>'amount')::bigint<100
    or (item->>'annualMinor')::bigint*(item->>'years')::int is distinct from (p->>'amount')::bigint
    or item->>'currency' is distinct from 'PHP' or coalesce(p->>'ref','') !~ '^[a-f0-9]{64}$'
    or p->>'idempotency_key' is distinct from p->>'ref'
 then raise exception 'Invalid receipt'; end if;
 oid:=(p->>'id')::uuid; paid:=to_timestamp((p->>'paidAt')::bigint);
 if paid is null or paid>at_time+interval '60 seconds' then raise exception 'Invalid payment time'; end if;
 select r.evidence into prior from tw_terms_v2.receipts r where r.order_id=oid;
 if found then
  if prior is distinct from evidence then raise exception 'Conflicting replay'; end if;
 else
  perform 1 from tw_identity.organization_database_quota_v1 q where q.org_id=org for update;
  if not found then raise exception 'Quota state unavailable'; end if;
  span:=tw_terms_v2.plan(org,paid,item);
  target_key:=case when product='TW_ANNUAL' then 'base' when item->>'action'='new' then oid::text else item->'targets'->>0 end;
  if exists(select from tw_terms_v2.periods r where r.scope_id=org and r.target_id=target_key
      and r.ends_at>(span->>'starts')::timestamptz) then raise exception 'Coverage conflict'; end if;
  insert into tw_terms_v2.receipts values(oid,org,p->>'payment',evidence,at_time);
  insert into tw_terms_v2.targets(scope_id,target_id,sku,unit_bytes)
    values(org,target_key,product,case product when 'TW_STORAGE' then 1000000000000 when 'TW_DATABASE' then 1000000000 else 0 end)
    on conflict(scope_id,target_id) do nothing;
  insert into tw_terms_v2.periods(scope_id,target_id,payment_ref,order_ref,line_ref,unit_no,action,price_revision,years,max_years,coverage_years,paid_at,starts_at,ends_at)
    values(org,target_key,p->>'payment',oid::text,product,1,case when product='TW_ANNUAL' and exists(select from tw_terms_v2.periods where scope_id=org and target_id='base') then 'extend' else item->>'action' end,
      (item->>'revision')::int,(item->>'years')::int,(item->>'maxYears')::int,(item->>'coverageYears')::int,
      paid,(span->>'starts')::timestamptz,(span->>'ends')::timestamptz);
 end if;
 return jsonb_build_object('applied',oid,'payment',p->>'payment');
end $$;
revoke all on function public.tw_renewal_v2 from public,authenticated,service_role;
grant execute on function public.tw_renewal_v2 to anon;

CREATE OR REPLACE FUNCTION tw_billing_private.subscription_target_v1(p_org uuid, p_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('organizationId',o.id,'name',o.name,
  'state',CASE WHEN EXISTS(SELECT FROM tw_terms_v2.periods r WHERE r.scope_id=o.id AND r.ends_at>p_at) OR EXISTS(SELECT FROM tw_billing_private.annual_checkout_claims_v1 c WHERE c.org_id=o.id AND NOT c.settled)
   OR EXISTS(SELECT FROM tw_billing_private.organization_invoices i WHERE i.org_id=o.id AND i.period_end>p_at)
   OR EXISTS(SELECT FROM tw_billing_private.storage_terms_v1 t WHERE t.org_id=o.id AND t.ends_at>p_at)
   THEN 'protected' WHEN s.sequence IS NOT NULL THEN 'manual' ELSE 'available' END,
  'endsAt',s.ends_at,'staffSeats',coalesce(s.staff,r.staff,0),
  'additionalDatabaseGb',coalesce(s.extra_db,r.extra_db,q.additional_gb,0),
  'managedStorageTb',coalesce(s.extra_tb,r.extra_tb,0),
  'savedPlan',r.org_id IS NOT NULL,
  'version',encode(sha256(convert_to(jsonb_build_array(o.id,o.owner_id,o.name,r.revision,r.saved_at,
    r.staff,r.extra_db,r.extra_tb,s.sequence,q.additional_gb,q.enforcement_enabled,q.policy_mode)::text,'UTF8')),'hex'))
 FROM tw_identity.organizations o
 JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id AND m.status='active'
 JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=o.id
 LEFT JOIN tw_billing_private.annual_reviews_v1 r ON r.org_id=o.id AND r.owner_id=o.owner_id
 LEFT JOIN tw_billing_private.manual_term_v1(o.id,p_at) s ON true
 WHERE o.id=p_org AND o.status='active'
$function$
;
CREATE OR REPLACE FUNCTION tw_billing_private.last_subscription_end_v1(p_org uuid)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT greatest(
  (SELECT max(ends_at) FROM tw_terms_v2.periods WHERE scope_id=p_org AND target_id='base' AND ends_at<=statement_timestamp()),
  (SELECT max(i.period_end) FROM tw_billing_private.organization_payment_receipts r
   JOIN tw_billing_private.organization_invoices i USING(invoice_id)
   WHERE i.org_id=p_org AND i.approved_quote_reference NOT LIKE 'storage-v1:%' AND i.period_end<=statement_timestamp()),
  (SELECT max(ends_at) FROM tw_billing_private.manual_subscriptions_v1
   WHERE org_id=p_org AND ends_at<=statement_timestamp()))
$function$
;
CREATE OR REPLACE FUNCTION tw_billing_private.paid_database_term_matches_v2(p_org uuid, p_additional integer)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM tw_billing_private.storage_capacity_v1(p_org,clock_timestamp()) a
  WHERE a.base_db=p_additional AND a.extra_tb=0)
$function$
;
do $$
declare x record; y record;
begin
 for x in select o.id,b.* from tw_identity.organizations o cross join lateral tw_billing_private.storage_capacity_v1(o.id,statement_timestamp()) b loop
  select * into strict y from tw_terms_v2.legacy_units(x.id,statement_timestamp()) where sku='TW_ANNUAL';
  if y.ends_at<>x.ends_at then raise exception 'Term parity failed'; end if;
 end loop;
end $$;
