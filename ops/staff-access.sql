-- Read-only test workspace snapshot. Set both names to the approved test scope.
-- No identity, case, payment, email or notification content is returned.
with selected as materialized (
 select o.id as org_id,g.id as group_id,g.status,g.owner_id
 from tw_identity.organizations o join tw_identity.groups g on g.org_id=o.id
 where o.name='TalaWorks Staff QA' and g.name='Staff Access QA' and o.status='active'
), fixture as materialized (
 select *,gen_random_uuid() outsider,gen_random_uuid() outside_org
 from selected where (select count(*) from selected)=1
), roster as materialized (
 select r.principal,r.position_no,tw_identity.member_of(f.org_id,r.principal) as seated,k.preset
 from fixture f cross join lateral tw_billing_private.roster_v1(f.org_id) r
 left join tw_identity.group_grants k on k.org_id=f.org_id and k.group_id=f.group_id
  and k.principal_id=r.principal
), boundary as materialized (
 select delta as offset_us,cap.staff_seats as seats
 from fixture f cross join (values(-1),(0),(1)) offsets(delta)
 left join lateral tw_billing_private.annual_term_v1(f.org_id) annual on true
 left join lateral tw_billing_private.storage_capacity_v1(f.org_id,
  annual.ends_at+delta*interval '1 microsecond') cap on annual.ends_at is not null
)
select f.status as group_status,
 tw_identity.member_of(f.org_id,f.owner_id) as group_owner_eligible,
 t.staff_seats as staff_capacity,
 (select count(*) from roster) as active_staff,
 (select count(*) from roster where seated) as seated_staff,
 (select count(*) from roster where preset='Viewer') as viewer_grants,
 (select count(*) from tw_identity.group_grants k where k.org_id=f.org_id
   and k.group_id=f.group_id and k.preset='Viewer') as stored_viewer_grants,
 (select count(*) from roster where seated and preset='Viewer') as seated_viewers,
 tw_identity.member_of(f.org_id,f.outsider) as outsider_member,
 tw_identity.member_of(f.outside_org,f.owner_id) as other_org_member,
 (select count(*) from tw_identity.scoped_notice_feed_v1(f.outsider,'staff',f.org_id)) as outsider_rows,
 (select count(*) from tw_identity.scoped_notice_feed_v1(f.owner_id,'staff',f.outside_org)) as other_org_rows,
 (select count(*) from tw_identity.data_submissions s where s.org_id=f.org_id and s.group_id=f.group_id
    and tw_identity.stage_access_v1(s,f.outsider)<>0) as outsider_stage_access,
 (select count(*) from tw_identity.data_submissions s where s.org_id=f.org_id and s.group_id=f.group_id
    and tw_identity.stage_access_v1(s,f.owner_id)=2) as owner_stage_access,
 (select jsonb_agg(b.seats order by b.offset_us) from boundary b) as seats_around_annual_end,
 -- Only capacity changes in this projection. Keep the current roster and grants.
 (select jsonb_agg((select count(*) from roster r
    where r.preset='Viewer' and r.position_no<=b.seats) order by b.offset_us)
   from boundary b) as eligible_viewers_around_annual_end
from fixture f left join lateral tw_billing_private.annual_term_v1(f.org_id) t on true;
