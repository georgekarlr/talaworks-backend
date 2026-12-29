-- Read-only boundary model for an independent staff seat. No fixture writes or sessions.
-- Require the reviewed membership and time rules before interpreting any model result.
with reviewed(signature,body_hash) as (values
 ('tw_identity.member_of(uuid,uuid)','6cc35de64bf68c3940d6a786be150e23'),
 ('tw_billing_private.access_v1(uuid,uuid)','4591acd2cd5c294bd00e4862218dfeb6'),
 ('tw_billing_private.roster_v1(uuid)','3148af54ad2a3fdc479be679446cdaea'),
 ('tw_billing_private.annual_term_v1(uuid)','1a27fd852e003c60916bd258f5a28ae9'),
 ('tw_billing_private.storage_capacity_v1(uuid,timestamptz)','1631902904bfe47dbfd04f1ed233101e'),
 ('tw_terms_v2.units(uuid,timestamptz)','632d26ed99ea877f2f856ac7134d611d'),
 ('tw_identity.stage_access_v1(tw_identity.data_submissions,uuid)','f2921c3080b6e696e44a4c587548951a'),
 ('tw_identity.scoped_notice_feed_v1(uuid,text,uuid)','480e38b855e44972a1bb6e90c1635349')
), drift as (
 select signature from reviewed left join pg_proc p on p.oid=to_regprocedure(signature)
 where md5(p.prosrc) is distinct from body_hash or p.provolatile is distinct from 's'
), scenarios(label,us,active_member,has_grant,rank_no,renewal,expected_member,expected_visible) as (
 values
 ('before seat end',-1,true,true,1,'none',true,true),
 ('at seat end',0,true,true,1,'none',false,false),
 ('after seat end',1,true,true,1,'none',false,false),
 ('grant removed',-1,true,false,1,'none',true,false),
 ('membership revoked',-1,false,true,1,'none',false,false),
 ('second in roster',-1,true,true,2,'none',false,false),
 ('continuous renewal',0,true,true,1,'paid',true,true),
 ('pending renewal',0,true,true,1,'pending',false,false),
 ('renewal gap',0,true,true,1,'late',false,false),
 ('renewal resumed',1,true,true,1,'late',true,true),
 ('annual term ends first',10,true,true,1,'paid',false,false)
), checks as (
 select s.*,anchor+us*interval '1 microsecond' as at_time,anchor
 from scenarios s cross join (values(timestamptz '2030-01-01 00:00:00Z')) b(anchor)
), capacity as (
 select c.*,a.seats from checks c left join lateral (
  select count(*) filter(where sku='TW_STAFF') seats from (
   select sku,range_agg(tstzrange(starts_at,ends_at,'[)')) as spans
   from (values
    ('base','TW_ANNUAL',anchor-interval '1 year',anchor+interval '10 microseconds',anchor-interval '1 year'),
    ('seat','TW_STAFF',anchor-interval '1 day',anchor,anchor-interval '1 day'),
    ('seat','TW_STAFF',anchor+case when renewal='late' then interval '1 microsecond' else interval '0' end,
       anchor+interval '1 day',case when renewal in ('paid','late') then anchor-interval '1 hour' end)
   ) periods(target_id,sku,starts_at,ends_at,paid_at)
   where paid_at<=at_time group by target_id,sku
  ) units cross join lateral unnest(spans) r
  where lower(r)<=at_time and upper(r)>at_time having bool_or(sku='TW_ANNUAL')
 ) a on true
), actual as (
 select *,active_member and coalesce(rank_no<=seats,false) as member from capacity
), failures as (
 select label from actual where member is distinct from expected_member
  or (member and has_grant) is distinct from expected_visible
)
select (select count(*) from reviewed) as definitions,
 array(select signature from drift) as changed,
 (select count(*) from actual) as scenarios,
 array(select label from failures) as mismatches,
 not exists(select from drift) and not exists(select from failures)
  and (select count(*) from actual)=11 as model_passed;
