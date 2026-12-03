-- Read-only aggregate audit for the disposable D3 validation clone.
-- Include released historical reservations: capacity release is not identity release.
-- Multipart/transfer/commit records reference the reservation's object, not a new allocation.
with inventory as (
 select 'applicant' as ledger, object_id, destination_id,
        case when released_at is null then 0 else 1 end as released
 from tw_identity.attachment_reservations
 union all
 select 'output', object_id, destination_id,
        case when released_at is null then 0 else 1 end
 from tw_identity.approval_output_reservations
 union all
 select 'workflow', object_id, destination_id, 0
 from tw_identity.workflow_attachment_reservations
), collisions as (
 select object_id, count(distinct ledger) as ledger_count,
        count(distinct destination_id) as destination_count,
        max(released) as includes_released
 from inventory
 group by object_id
 having count(*) > 1
)
select (select count(*) from inventory) as reservation_rows,
       (select count(distinct object_id) from inventory) as distinct_objects,
       count(*) as duplicate_objects,
       count(case when ledger_count > 1 then 1 end) as cross_ledger_objects,
       count(case when destination_count > 1 then 1 end) as cross_destination_objects,
       count(case when includes_released = 1 then 1 end) as released_collision_objects
from collisions;
