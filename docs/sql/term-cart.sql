create table tw_terms_v2.carts (
 scope uuid primary key references tw_identity.organizations(id), revision bigint not null default 1,
 entries jsonb not null default '[]' check(jsonb_array_length(entries)<=40),
 changed timestamptz not null default now()
);
alter table tw_terms_v2.carts enable row level security;
revoke all on tw_terms_v2.carts from public,anon,authenticated,service_role;

create function tw_terms_v2.cart(scope_key uuid, req jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare saved tw_terms_v2.carts; act text:=req->>'op'; product text:=req->>'sku'; slot text:=req->>'target';
 quantity int:=coalesce((req->>'qty')::integer,1); years int:=(req->>'years')::int; draft jsonb;
begin
 if act='read' then
   select * into saved from tw_terms_v2.carts where scope=scope_key;
 else
   insert into tw_terms_v2.carts(scope) values(scope_key) on conflict do nothing;
   select * into strict saved from tw_terms_v2.carts where scope=scope_key for update;
 end if;
 if saved.scope is null then return jsonb_build_object('revision',0,'entries','[]'::jsonb); end if;
 draft:=saved.entries;
 if saved.changed+make_interval(days=>coalesce((req->>'days')::integer,30))<=statement_timestamp() then draft:='[]'; end if;
 if act='read' then return jsonb_build_object('revision',saved.revision,'entries',draft); end if;
 if (req->>'revision')::bigint is distinct from saved.revision and not (saved.revision=1 and saved.entries='[]' and req->>'revision'='0') then raise exception 'Refresh cart'; end if;
 if act='add' then
  if product is null or product not in ('TW_ANNUAL','TW_STAFF','TW_DATABASE','TW_STORAGE') or years is null or years not between 1 and 9999
    or quantity not between 1 and 40 or quantity+jsonb_array_length(draft)>40
    or (slot is not null and length(slot) not between 1 and 200)
    or ((slot is not null or product like '%ANNUAL') and (quantity<>1 or exists(
        select from jsonb_array_elements(draft) e where e->>'sku'=product and (product like '%ANNUAL' or e->>'target'=slot))))
  then raise exception 'Invalid or repeated unit'; end if;
  for n in 1..quantity loop
    draft:=draft||jsonb_build_array(jsonb_build_object('key',gen_random_uuid(),'sku',product,'years',years,'target',slot));
  end loop;
 elsif act='remove' then
  if not exists(select from jsonb_array_elements(draft) e where e->>'key'=req->>'key') then raise exception 'Refresh cart'; end if;
  select coalesce(jsonb_agg(e order by n),'[]') into draft from jsonb_array_elements(draft) with ordinality u(e,n) where e->>'key'<>req->>'key';
 else raise exception 'Unknown cart operation'; end if;
 update tw_terms_v2.carts set revision=revision+1,entries=draft,changed=statement_timestamp() where scope=scope_key returning * into saved;
 return jsonb_build_object('revision',saved.revision,'entries',draft);
end $$;
create function tw_terms_v2.clear_purchased(scope_key uuid,purchased jsonb) returns void language sql set search_path='' as $$
 update tw_terms_v2.carts set entries=(select coalesce(jsonb_agg(e order by n),'[]') from jsonb_array_elements(entries) with ordinality u(e,n)
   where not purchased @> jsonb_build_array(e)), revision=revision+1
 where scope=scope_key and exists(select from jsonb_array_elements(entries) e where purchased @> jsonb_build_array(e))
$$;
revoke all on function tw_terms_v2.cart,tw_terms_v2.clear_purchased from public,anon,authenticated,service_role;
create or replace function tw_terms_v2.plan(org uuid, stamp timestamptz, selection jsonb)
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
 if product='TW_STAFF' and not base_active and not coalesce((selection->>'pairedBase')::boolean,false) then raise exception 'Renew organization first'; end if;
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

create function tw_terms_v2.cart_spans(org uuid, stamp timestamptz, lines jsonb)
returns jsonb language plpgsql stable set search_path='' as $$
declare paired boolean; line jsonb; spans jsonb:='[]';
begin
 select exists(select from jsonb_array_elements(lines) e where e->>'sku'='TW_ANNUAL') into paired;
 for line in select value from jsonb_array_elements(lines) loop
  spans:=spans||jsonb_build_array(tw_terms_v2.plan(org,stamp,line||jsonb_build_object('pairedBase',paired)));
 end loop;
 return spans;
end $$;
revoke all on function tw_terms_v2.cart_spans from public,anon,authenticated,service_role;

create table tw_terms_v2.cart_issues(
 order_id uuid references tw_terms_v2.receipts(order_id), line_key text, reason text not null, checked timestamptz not null,
 primary key(order_id,line_key)
);
alter table tw_terms_v2.cart_issues enable row level security;
revoke all on tw_terms_v2.cart_issues from public,anon,authenticated,service_role;

create function tw_terms_v2.fulfill(org uuid,p jsonb) returns jsonb language plpgsql set search_path='' as $$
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
 return jsonb_build_object('applied',case when pending=0 then oid end,'payment',p->>'payment','complete',complete,'pending',pending);
end $$;
revoke all on function tw_terms_v2.fulfill from public,anon,authenticated,service_role;
create or replace function public.tw_renewal_v2(p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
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
 if p->>'action'='cart' then return tw_terms_v2.cart(org,item); end if;
 if p->>'action'='cartPreview' then return jsonb_build_object('spans',tw_terms_v2.cart_spans(org,at_time,item)); end if;
 if p->>'action'='settle' and item->>'version'='3' then return tw_terms_v2.fulfill(org,p); end if;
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

