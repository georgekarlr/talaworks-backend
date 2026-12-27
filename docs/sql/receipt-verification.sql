-- Verify the immutable purchase and all existing unit receipts before skipping any line.
-- A missing line is retryable. A contradictory one needs investigation.
create function tw_terms_v2.receipt_gaps(owner_key uuid, order_key uuid, provider_id text,
 paid_time timestamptz, expected bigint, spec jsonb) returns int
language plpgsql stable set search_path='' as $guard$
declare entries jsonb:=spec->'lines'; wanted int; found_units int;
begin
 if owner_key is null or order_key is null or paid_time is null or not isfinite(paid_time)
  or expected is null or expected<100 or nullif(provider_id,'') is null
  or spec->>'app' is distinct from 'talaworks' or spec->>'currency' is distinct from 'PHP'
  or spec->>'version' is distinct from '3' or jsonb_typeof(entries) is distinct from 'array'
  or (spec->>'totalMinor')::bigint is distinct from expected
 then raise exception 'Invalid cart receipt'; end if;
 wanted:=jsonb_array_length(entries);
 if wanted not between 1 and 40
  or (select count(distinct e->>'key') from jsonb_array_elements(entries) e)<>wanted
  or (select sum((e->>'net')::bigint) from jsonb_array_elements(entries) e) is distinct from expected
  or exists(select from jsonb_array_elements(entries) e where
    coalesce(e->>'key','') !~ '^[0-9a-f-]{36}$' or e->>'app' is distinct from 'talaworks'
    or e->>'currency' is distinct from 'PHP' or e->>'quantity' is distinct from '1'
    or coalesce(e->>'sku','') not in ('TW_ANNUAL','TW_STAFF','TW_STORAGE','TW_DATABASE')
    or coalesce((e->>'net')::bigint,0)<1 or coalesce((e->>'net')::bigint>(e->>'totalMinor')::bigint,true)
    or coalesce(e->>'action','') not in ('new','extend')
    or jsonb_typeof(e->'targets') is distinct from 'array'
    or jsonb_array_length(e->'targets')<>case when e->>'action'='new' then 0 else 1 end
    or (e->>'action'='extend' and nullif(e->'targets'->>0,'') is null)
    or (e->>'sku'='TW_ANNUAL' and e->>'action'='extend' and e->'targets'->>0 is distinct from 'base'))
 then raise exception 'Invalid cart lines'; end if;
 select count(*) into found_units from tw_terms_v2.periods r where r.order_ref=order_key::text;
 if found_units>wanted or exists(
  select from tw_terms_v2.periods r
  left join tw_terms_v2.targets t using(scope_id,target_id)
  left join jsonb_array_elements(entries) e on r.line_ref=e->>'key'
  where (r.order_ref=order_key::text or r.payment_ref=provider_id) and
   ((r.scope_id,r.order_ref,r.payment_ref,r.paid_at,r.unit_no,r.action,r.years,r.price_revision,r.max_years,r.coverage_years,t.sku)
     is distinct from
    (owner_key,order_key::text,provider_id,paid_time,1,e->>'action',(e->>'years')::int,(e->>'revision')::int,
     (e->>'maxYears')::int,(e->>'coverageYears')::int,e->>'sku')
    or r.target_id is distinct from case when e->>'sku'='TW_ANNUAL' then 'base' else case when e->>'action'='new' then order_key::text||':'||(e->>'key') else e->'targets'->>0 end end))
 then raise exception 'Cart receipt conflict'; end if;
 return wanted-found_units;
end $guard$;
revoke all on function tw_terms_v2.receipt_gaps from public,anon,authenticated,service_role;

create or replace function tw_terms_v2.fulfill(org uuid,p jsonb) returns jsonb language plpgsql set search_path='' as $$
declare oid uuid:=(p->>'id')::uuid; item jsonb:=p->'plan'; paid timestamptz:=to_timestamp((p->>'paidAt')::bigint);
 evidence jsonb:=p-'event'; prior jsonb; line jsonb; target_key text; product text; span jsonb;
 paired boolean; base_failed boolean:=false; pending int:=0; complete int:=0;
begin
 if coalesce(p->>'payment','') !~ '^pay_[a-zA-Z0-9_-]+$' or coalesce(p->>'intent','') !~ '^pi_[a-zA-Z0-9_-]+$'
   or paid is null or paid>statement_timestamp()+interval '60 seconds' or p->>'amount' is distinct from item->>'totalMinor'
   or item->>'currency' is distinct from 'PHP' or item->>'app' is distinct from 'talaworks'
   or coalesce(p->>'ref','') !~ '^[a-f0-9]{64}$' or p->>'idempotency_key' is distinct from p->>'ref'
   or (select sum((x->>'net')::bigint) from jsonb_array_elements(item->'lines') x) is distinct from (p->>'amount')::bigint
 then raise exception 'Invalid payment'; end if;
 perform tw_terms_v2.receipt_gaps(org,oid,p->>'payment',paid,(p->>'amount')::bigint,item);
 select r.evidence into prior from tw_terms_v2.receipts r where r.order_id=oid;
 if found then
  if prior is distinct from evidence then raise exception 'Receipt mismatch'; end if;
 else
  insert into tw_terms_v2.receipts values(oid,org,p->>'payment',evidence,now());
  perform tw_terms_v2.clear_purchased(org,item->'entries');
 end if;
 perform 1 from tw_identity.organization_database_quota_v1 q where q.org_id=org for update;
 if not found then raise exception 'Missing quota'; end if;
 select exists(select from jsonb_array_elements(item->'lines') e where e->>'sku'='TW_ANNUAL') into paired;
 for line in select value from jsonb_array_elements(item->'lines') order by (value->>'sku'='TW_ANNUAL') desc loop
  product:=line->>'sku';
  begin
   if not exists(select from tw_terms_v2.periods r where r.order_ref=oid::text and r.line_ref=line->>'key' and r.scope_id=org) then
    if product='TW_STAFF' and base_failed then raise exception 'Wait for organization'; end if;
    span:=tw_terms_v2.plan(org,paid,line||jsonb_build_object('pairedBase',paired));
    target_key:=case when product='TW_ANNUAL' then 'base' when line->>'action'='new' then oid::text||':'||(line->>'key') else line->'targets'->>0 end;
    if exists(select from tw_terms_v2.periods r where r.scope_id=org and r.target_id=target_key and r.ends_at>(span->>'starts')::timestamptz)
      then raise exception 'Period moved'; end if;
    insert into tw_terms_v2.targets(scope_id,target_id,sku,unit_bytes)
      values(org,target_key,product,case product when 'TW_STORAGE' then 1000000000000 when 'TW_DATABASE' then 1000000000 else 0 end)
      on conflict(scope_id,target_id) do nothing;
    insert into tw_terms_v2.periods(scope_id,target_id,payment_ref,order_ref,line_ref,unit_no,action,price_revision,years,max_years,coverage_years,paid_at,starts_at,ends_at)
     values(org,target_key,p->>'payment',oid::text,line->>'key',1,line->>'action',(line->>'revision')::int,
     (line->>'years')::int,(line->>'maxYears')::int,(line->>'coverageYears')::int,paid,(span->>'starts')::timestamptz,(span->>'ends')::timestamptz);
   end if;
   update tw_terms_v2.cart_issues r set reason='resolved',checked=now() where r.order_id=oid and r.line_key=line->>'key';
   complete:=complete+1;
  exception when others then
   if product='TW_ANNUAL' then base_failed:=true; end if;
   pending:=pending+1;
   insert into tw_terms_v2.cart_issues values(oid,line->>'key',sqlstate,now())
    on conflict(order_id,line_key) do update set reason=excluded.reason,checked=now();
  end;
 end loop;
 if tw_terms_v2.receipt_gaps(org,oid,p->>'payment',paid,(p->>'amount')::bigint,item)<>pending then raise exception 'Incomplete receipt verification'; end if;
 return jsonb_build_object('applied',case when pending=0 then oid end,'payment',p->>'payment','complete',complete,'pending',pending);
end $$;
