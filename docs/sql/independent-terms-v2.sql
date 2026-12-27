-- Shadow foundation only. No payment, access, quota or scheduled work is changed.
create schema tw_terms_v2;
revoke all on schema tw_terms_v2 from public, anon, authenticated, service_role;
create table tw_terms_v2.targets(
 scope_id uuid not null references tw_identity.organizations(id),
 target_id text not null check(length(target_id) between 1 and 200),
 sku text not null check(sku in ('TW_ANNUAL','TW_DATABASE','TW_STORAGE','TW_STAFF')),
 unit_bytes bigint not null check(case when sku in ('TW_DATABASE','TW_STORAGE') then unit_bytes>0 else unit_bytes=0 end),
 created_at timestamptz not null default statement_timestamp(),
 primary key(scope_id,target_id)
);
create unique index one_base on tw_terms_v2.targets(scope_id) where sku='TW_ANNUAL';
create table tw_terms_v2.periods(
 scope_id uuid not null, target_id text not null,
 payment_ref text not null check(length(payment_ref) between 1 and 200),
 order_ref text not null check(length(order_ref) between 1 and 200),
 line_ref text not null check(length(line_ref) between 1 and 200),
 unit_no integer not null check(unit_no>0),
 action text not null check(action in ('new','extend')),
 price_revision integer not null check(price_revision>0),
 years integer not null check(years between 1 and max_years),
 max_years integer not null check(max_years between 1 and coverage_years),
 coverage_years integer not null check(coverage_years between 1 and 9999),
 paid_at timestamptz not null, starts_at timestamptz not null, ends_at timestamptz not null,
 check(isfinite(paid_at) and isfinite(ends_at) and paid_at<=starts_at and starts_at<ends_at),
 primary key(payment_ref,line_ref,unit_no),
 unique(order_ref,line_ref,unit_no),
 unique(scope_id,target_id,starts_at),
 foreign key(scope_id,target_id) references tw_terms_v2.targets(scope_id,target_id)
);
create unique index one_origin on tw_terms_v2.periods(scope_id,target_id) where action='new';
alter table tw_terms_v2.targets enable row level security;
alter table tw_terms_v2.periods enable row level security;
revoke all on tw_terms_v2.targets,tw_terms_v2.periods from public,anon,authenticated,service_role;

-- Preview time is supplied by the trusted caller. At fulfillment it is the verified paid instant.
create function tw_terms_v2.preview_period(
 p_paid timestamptz,p_through timestamptz,p_years integer,p_max integer,p_coverage integer,
 p_anniversary date default null
) returns table(starts_at timestamptz,ends_at timestamptz)
language plpgsql immutable set search_path='' as $$
declare local_start timestamp; next_date timestamp;
begin
 if p_paid is null or not isfinite(p_paid) or not coalesce(isfinite(p_through),true)
    or not coalesce(p_years between 1 and p_max and p_max between 1 and p_coverage
       and p_coverage<=9999,false) then raise exception 'Invalid term selection'; end if;
 starts_at:=greatest(p_paid,p_through);
 local_start:=starts_at at time zone 'Asia/Manila';
 next_date:=local_start+make_interval(years=>p_years);
 -- Restore a Feb 29 anniversary only on the same contiguous timeline.
 if p_through>=p_paid and to_char(p_anniversary,'MMDD')='0229'
    and to_char(local_start,'MMDD')='0228' and to_char(next_date+interval '1 day','MMDD')='0229'
 then next_date:=next_date+interval '1 day'; end if;
 if next_date>(p_paid at time zone 'Asia/Manila')+make_interval(years=>p_coverage)
 then raise exception 'Coverage limit exceeded'; end if;
 ends_at:=next_date at time zone 'Asia/Manila';
 return next;
end $$;
revoke all on function tw_terms_v2.preview_period from public,anon,authenticated,service_role;

-- Use the same audited eligibility checks as annual_term_v1. Manual capacity takes
-- effect only outside paid coverage. A saved estimate never contributes a row.
create function tw_terms_v2.legacy_units(p_scope uuid,p_at timestamptz)
returns table(target_id text,sku text,unit_bytes bigint,starts_at timestamptz,ends_at timestamptz)
language sql stable set search_path='' as $$
 with paid as materialized (
  select * from tw_billing_private.annual_coverage_v2(p_scope,p_at)
 ), base as (
  select 'invoice:'||invoice_id origin,starts_at,ends_at,staff_seats staff,extra_db,extra_tb from paid
  union all
  select 'manual:'||m.sequence,m.starts_at,m.ends_at,m.staff,m.extra_db,m.extra_tb
  from tw_billing_private.manual_term_v1(p_scope,p_at) m where not exists(select from paid)
 ), extras as (
  select b.origin,v.kind,v.units,b.starts_at,b.ends_at from base b
  cross join lateral (values ('TW_STAFF',b.staff),('TW_DATABASE',b.extra_db),('TW_STORAGE',b.extra_tb)) v(kind,units)
  union all
  select 'storage:'||t.extension_id,case when t.kind='files' then 'TW_STORAGE' else 'TW_DATABASE' end,
    t.units,t.starts_at,t.ends_at from tw_billing_private.storage_terms_v1 t
    where t.org_id=p_scope and t.starts_at<=p_at and p_at<t.ends_at and exists(select from paid)
 )
 select 'base','TW_ANNUAL',0::bigint,b.starts_at,b.ends_at from base b
 union all
 select e.origin||':'||e.kind||':'||n,e.kind,
 case e.kind when 'TW_DATABASE' then 1000000000::bigint when 'TW_STORAGE' then 1000000000000::bigint else 0 end,
 e.starts_at,e.ends_at from extras e cross join lateral generate_series(1,e.units) n
$$;
revoke all on function tw_terms_v2.legacy_units from public,anon,authenticated,service_role;
do $$
begin
 if (select ends_at from tw_terms_v2.preview_period('2024-02-29 10:00+08',null,1,5,10))<>'2025-02-28 10:00+08'::timestamptz
 or has_schema_privilege('authenticated','tw_terms_v2','usage')
 then raise exception 'Private projection preflight failed'; end if;
end $$;
