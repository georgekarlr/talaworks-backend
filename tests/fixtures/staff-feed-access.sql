-- Disposable only. No payment provider, legacy purchases or appointments in this case.
-- The membership, seat, term and stage functions below mirror the deployed definitions.
alter table tw_identity.memberships add column id uuid default gen_random_uuid(),add column joined_at timestamptz default now();
create table tw_billing_private.seat_preferences_v1(org_id uuid primary key,priority uuid[]);
create table tw_identity.organization_database_quota_v1(org_id uuid primary key,additional_gb int);
create schema tw_terms_v2;
create table tw_terms_v2.targets(scope_id uuid,target_id text,sku text,unit_bytes bigint,primary key(scope_id,target_id));
create table tw_terms_v2.periods(scope_id uuid,target_id text,starts_at timestamptz,ends_at timestamptz,paid_at timestamptz);
create function tw_terms_v2.legacy_units(uuid,timestamptz) returns table(target_id text,sku text,unit_bytes bigint,starts_at timestamptz,ends_at timestamptz)
 language sql stable as $$select null::text,null::text,null::bigint,null::timestamptz,null::timestamptz where false$$;
create function tw_billing_private.last_subscription_end_v1(uuid) returns timestamptz language sql stable as $$
 select max(ends_at) from tw_terms_v2.periods where scope_id=$1 and target_id='base' and ends_at<=statement_timestamp()
$$;
alter table tw_identity.appointment_events_v1 add column slot timestamp,add column created_at timestamptz,add column state text;
create function tw_identity.appointment_rule_v1(tw_identity.data_submissions) returns jsonb language sql as $$select null::jsonb$$;
create function tw_identity.appointment_state_v1(tw_identity.appointment_events_v1) returns text language sql as $$select $1.state$$;
create unique index fixture_group_grants on tw_identity.group_grants(group_id,principal_id);
create index fixture_staff_grants on tw_identity.group_grants(principal_id,org_id,group_id) include(preset);
drop function tw_billing_private.annual_term_v1(uuid);
drop function tw_identity.stage_access_v1(tw_identity.data_submissions,uuid);
CREATE OR REPLACE FUNCTION tw_terms_v2.units(org uuid, at_time timestamp with time zone)
 RETURNS TABLE(target text, sku text, bytes bigint, since timestamp with time zone, through_at timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION tw_billing_private.storage_capacity_v1(p_org uuid, p_at timestamp with time zone)
 RETURNS TABLE(ends_at timestamp with time zone, staff_seats integer, base_db integer, extra_db integer, extra_tb integer)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select max(u.through_at) filter(where u.sku='TW_ANNUAL'),
 count(*) filter(where u.sku='TW_STAFF')::int,q.additional_gb,
 count(*) filter(where u.sku='TW_DATABASE')::int,count(*) filter(where u.sku='TW_STORAGE')::int
 from tw_terms_v2.units(p_org,p_at) u
 join tw_identity.organization_database_quota_v1 q on q.org_id=p_org
 where u.through_at>p_at
 group by q.additional_gb having bool_or(u.sku='TW_ANNUAL')
$function$;

CREATE OR REPLACE FUNCTION tw_billing_private.annual_term_v1(p_org uuid)
 RETURNS TABLE(ends_at timestamp with time zone, staff_seats integer, file_bytes bigint, database_bytes bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT a.ends_at,a.staff_seats,1000000000::bigint+a.extra_tb::bigint*1000000000000,
  (1::bigint+a.extra_db)*1000000000
 FROM tw_billing_private.storage_capacity_v1(p_org,statement_timestamp()) a
$function$;

CREATE OR REPLACE FUNCTION tw_billing_private.roster_v1(p_org uuid)
 RETURNS TABLE(principal uuid, position_no bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT m.principal_id,row_number() over(order by array_position(s.priority,m.principal_id) nulls last,m.joined_at,m.id)
 FROM tw_identity.memberships m JOIN tw_identity.organizations o ON o.id=m.org_id
 LEFT JOIN tw_billing_private.seat_preferences_v1 s ON s.org_id=o.id
 WHERE m.org_id=p_org AND m.status='active' AND m.principal_id<>o.owner_id AND o.status='active'
$function$;

CREATE OR REPLACE FUNCTION tw_billing_private.access_v1(p_org uuid, p_actor uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT CASE WHEN a.ends_at IS NULL THEN
  CASE WHEN tw_billing_private.last_subscription_end_v1(o.id) IS NOT NULL THEN 'expired' ELSE 'unsubscribed' END
 WHEN o.owner_id=p_actor OR EXISTS (SELECT 1 FROM tw_billing_private.roster_v1(o.id) s WHERE s.principal=p_actor AND s.position_no<=a.staff_seats)
 THEN 'active' ELSE 'seat_required' END
 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id
 LEFT JOIN tw_billing_private.annual_term_v1(o.id) a ON true
 WHERE o.id=p_org AND o.status='active' AND m.status='active' AND m.principal_id=p_actor
$function$;

CREATE OR REPLACE FUNCTION tw_identity.member_of(p_org uuid, p_actor uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce(tw_billing_private.access_v1(p_org,p_actor)='active',false)
$function$;

CREATE OR REPLACE FUNCTION tw_identity.stage_access_v1(s tw_identity.data_submissions, who uuid)
 RETURNS integer
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare role_name text; level_no int; restricted int;
begin
 select k.preset into role_name from tw_identity.group_grants k
 where k.org_id=s.org_id and k.group_id=s.group_id and k.principal_id=who;
 if role_name is null or who is null then return 0;end if;
 if role_name='Owner' then return 2;end if;
 level_no:=case when role_name='Viewer' then 1 else 2 end;
 if s.interactive_state is null or not exists(select from tw_identity.stage_limits_v1 l
    where l.org_id=s.org_id and l.group_id=s.group_id and l.principal_id=who)
 then return level_no;end if;
 select min(case when l.permission='none' then 0 when l.permission='read' then 1 else 2 end) into restricted
 from tw_identity.intake_rule_versions v cross join lateral jsonb_array_elements(v.interactive_definition->'forms') f
 left join tw_identity.stage_limits_v1 l on l.org_id=s.org_id and l.group_id=s.group_id
   and l.principal_id=who and l.stage_id=(f->>'stage')::uuid
 where v.org_id=s.org_id and v.group_id=s.group_id and v.version=s.rule_version
  and s.interactive_state->'path' ? (f->>'id');
 return least(level_no,coalesce(restricted,0));
end $function$;
