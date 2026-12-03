#!/usr/bin/env bash
# Sourced only by the disposable runner inside a dedicated cloned database.
# Existing admission stays disabled outside the fixture. No provider activity.
run_disposable_workflow_attachment_concurrency() (
  set -euo pipefail
  local org group dst proof extra app1 visit1 step1 unit1 app2 visit2 step2 unit2 value
  local org2 group2 dst2 proof2 extra2
  local first second owner same next other full over freeze receipt1 receipt2
  admin -f tests/sql/workflow-attachment-race-fixture.sql
  scope_row() {
    admin -At -F '|' -c "select org_id,group_id,destination_id,proof_id,extra_id,application_id,visit_id,step_instance_id,submission_id from tw_workflow_race.scope where label='$1'"
  }
  IFS='|' read -r org group dst proof extra app1 visit1 step1 unit1 <<< "$(scope_row first)"
  IFS='|' read -r org2 group2 dst2 proof2 extra2 app2 visit2 step2 unit2 <<< "$(scope_row second)"
  for value in "$org" "$group" "$dst" "$proof" "$extra" "$app1" "$visit1" "$step1" "$unit1" "$org2" "$group2" "$dst2" "$proof2" "$extra2" "$app2" "$visit2" "$step2" "$unit2"; do
    [[ "$value" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
  done
  [[ "$org" == "$org2" && "$group" == "$group2" && "$dst" == "$dst2" && "$proof" == "$proof2" && "$extra" == "$extra2" ]]
  [[ "$app1" != "$app2" && "$visit1" != "$visit2" && "$step1" != "$step2" && "$unit1" != "$unit2" ]]
  first="set local request.jwt.claims='{\"sub\":\"00000000-0000-4000-8000-000000000002\",\"session_id\":\"10000000-0000-4000-8000-000000000002\"}';"
  second="set local request.jwt.claims='{\"sub\":\"00000000-0000-4000-8000-000000000003\",\"session_id\":\"10000000-0000-4000-8000-000000000003\"}';"
  owner="set local request.jwt.claims='{\"sub\":\"00000000-0000-4000-8000-000000000001\",\"session_id\":\"10000000-0000-4000-8000-000000000001\"}';"
  reserve_statement() {
    local actor="$1" app="$2" visit="$3" step="$4" unit="$5" revision="$6" field="$7" key="$8" bytes="$9"
    printf '%s' "$actor select tw_identity.workflow_reserve_attachment('$org','$group','$app','$visit','$step','$unit',$revision,1,$revision,'$field','$key',$bytes,'application/pdf',repeat('c',64));"
  }
  same="$(reserve_statement "$first" "$app1" "$visit1" "$step1" "$unit1" 2 "$proof" 93000000-0000-4000-8000-000000000001 300)"
  disposable_race workflow-reserve-replay "$same" "$same" success ""
  receipt1="$(grep -E '^\{.*\}$' "$work/race-workflow-reserve-replay/first.log")"
  receipt2="$(grep -E '^\{.*\}$' "$work/race-workflow-reserve-replay/second.log")"
  [[ -n "$receipt1" && "$receipt1" != *$'\n'* && "$receipt1" == "$receipt2" ]]
  next="$(reserve_statement "$first" "$app1" "$visit1" "$step1" "$unit1" 3 "$proof" 93000000-0000-4000-8000-000000000002 200)"
  other="$(reserve_statement "$first" "$app1" "$visit1" "$step1" "$unit1" 3 "$proof" 93000000-0000-4000-8000-000000000003 200)"
  disposable_race workflow-reserve-stale "$next" "$other" 40001 'Workflow reservation revision conflict'
  full="$(reserve_statement "$second" "$app2" "$visit2" "$step2" "$unit2" 2 "$proof" 93000000-0000-4000-8000-000000000004 500)"
  over="$(reserve_statement "$first" "$app1" "$visit1" "$step1" "$unit1" 4 "$extra" 93000000-0000-4000-8000-000000000005 1)"
  disposable_race workflow-reserve-quota "$full" "$over" 40001 'Workflow attachment capacity exceeded'
  freeze="$owner select tw_identity.workflow_request_owner_deletion('$org','$group','$visit2',3,'93000000-0000-4000-8000-000000000006',true);"
  disposable_race workflow-reserve-freeze "$freeze" "$full" 42501 'Workflow visit unavailable'
  admin <<SQL
do \$\$begin
 if tw_identity.destination_charged_bytes('$dst') is distinct from 1000::numeric
 or (select count(*) from tw_identity.workflow_attachment_reservations where destination_id='$dst')<>3
 or (select count(*) from tw_identity.workflow_attachment_reservations where submission_id='$unit1' and field_id='$proof')<>2
 or (select count(*) from tw_identity.workflow_attachment_reservations where submission_id='$unit2' and field_id='$proof')<>1
 or (select count(*) from tw_identity.workflow_attachment_reservation_receipts m join tw_identity.workflow_attachment_reservations r on r.id=m.reservation_id where r.destination_id='$dst')<>3
 or (select count(*) from tw_identity.audit a join tw_identity.workflow_attachment_reservations r on r.id=a.target_id where a.event='workflow_attachment_reserved' and r.destination_id='$dst')<>3
 or (select revision from tw_identity.workflow_visits where id='$visit1') is distinct from 4
 or (select revision from tw_identity.workflow_submission_units where id='$unit1') is distinct from 4
 or (select revision from tw_identity.workflow_visits where id='$visit2') is distinct from 4
 or (select revision from tw_identity.workflow_submission_units where id='$unit2') is distinct from 3
 or (select count(*) from tw_identity.workflow_step_instances where id in ('$step1','$step2') and revision=1)<>2
 or (select count(*) from tw_identity.workflow_owner_deletions where visit_id='$visit2')<>1
 or exists(select 1 from tw_identity.workflow_attachment_reservations where request_key in ('93000000-0000-4000-8000-000000000003','93000000-0000-4000-8000-000000000005'))
 then raise exception 'Workflow reservation race invariant failed';end if;
end \$\$;
SQL
  # Synthetic coexistence only: normal workflow admission remains disabled.
  # Seed D2 policy snapshots in this clone, then restore active group status.
  local legacy_draft=94000000-0000-4000-8000-000000000001 legacy_case=94000000-0000-4000-8000-000000000002
  local output_draft=94000000-0000-4000-8000-000000000003 legacy_slot=94000000-0000-4000-8000-000000000004 output_slot=94000000-0000-4000-8000-000000000005
  local manifest d2a d2b outa outb w1 w2 w3 w4
  admin <<SQL
begin;
update tw_identity.groups set status='paused' where id='$group' and org_id='$org';
-- The private output reservation checks configured_destination_accepts_new_files,
-- which also requires the cleanup/lifecycle and managed-worker gates.
update tw_identity.data_intake_gate set enabled=true,processing_enabled=true,attachment_planning_enabled=true,attachment_reservations_enabled=true,attachment_transfers_enabled=true,approval_output_enabled=true,
 attachment_cleanup_enabled=true,file_lifecycle_enabled=true,managed_cleanup_worker_enabled=true where singleton;
insert into tw_identity.intake_rule_versions(org_id,group_id,version,instructions,metadata_fields,repeat_policy,published_by)
values('$org','$group',1,'Fixture','[]','concurrent','00000000-0000-4000-8000-000000000001');
insert into tw_identity.attachment_rule_versions(org_id,group_id,rule_version,mode,destination_id,slots,published_by)
values('$org','$group',1,'talaworks_managed','$dst','[{"slotId":"$legacy_slot","label":"Fixture document","minFiles":1,"maxFiles":2,"maxBytes":null,"allowedMimeTypes":["application/pdf"]}]','00000000-0000-4000-8000-000000000001');
insert into tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,policy,destination_id,slots)
values('$org','$group',1,'required_files','$dst','[{"slotId":"$output_slot","label":"Decision document","minFiles":1,"maxFiles":2,"maxBytes":null,"allowedMimeTypes":["application/pdf"]}]');
insert into tw_identity.group_attachment_plans(org_id,group_id,mode,destination_id,slots)
select org_id,group_id,mode,destination_id,slots from tw_identity.attachment_rule_versions where org_id='$org' and group_id='$group' and rule_version=1;
update tw_identity.groups set status='active' where id='$group' and org_id='$org';
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key)
values('$legacy_draft','$org','$group','00000000-0000-4000-8000-000000000002',1,gen_random_uuid());
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id)
values('$legacy_case','$org','$group','00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),'submitted',now(),gen_random_uuid());
insert into tw_identity.data_case_workflow(submission_id,state) values('$legacy_case','in_review');
insert into tw_identity.approval_output_drafts(id,submission_id,author_id,case_revision)
values('$output_draft','$legacy_case','00000000-0000-4000-8000-000000000001',1);
commit;
SQL
  manifest="set local tw.runtime_destinations='[{\"destinationId\":\"$dst\",\"mode\":\"talaworks_managed\",\"fingerprint\":\"$(printf '%064d' 0 | tr 0 a)\"}]';"
  # Verify prerequisite predicates in a separate transaction before any mixed
  # race, so a missing binding/gate cannot masquerade as a quota regression.
  admin <<SQL
begin;
$manifest
do \$\$begin
 if tw_identity.configured_destination_accepts_new_files('$dst') is distinct from true
 or tw_identity.destination_charged_bytes('$dst') is distinct from 1000::numeric
 then raise exception 'Cross-ledger race fixture destination not ready';end if;
end \$\$;
rollback;
SQL
  d2a="$first $manifest select (tw_identity.reserve_attachment('$legacy_draft',1,'$legacy_slot','94000000-0000-4000-8000-000000000011',250,'application/pdf',repeat('c',64))).id;"
  d2b="$first $manifest select (tw_identity.reserve_attachment('$legacy_draft',1,'$legacy_slot','94000000-0000-4000-8000-000000000012',251,'application/pdf',repeat('c',64))).id;"
  outa="$owner $manifest select tw_identity.reserve_output_attachment('$output_draft',1,'$output_slot','94000000-0000-4000-8000-000000000013',500,'application/pdf',repeat('c',64))->>'reservationId';"
  outb="$owner $manifest select tw_identity.reserve_output_attachment('$output_draft',1,'$output_slot','94000000-0000-4000-8000-000000000014',251,'application/pdf',repeat('c',64))->>'reservationId';"
  w1="$(reserve_statement "$first" "$app1" "$visit1" "$step1" "$unit1" 4 "$extra" 94000000-0000-4000-8000-000000000021 251)"
  w2="$(reserve_statement "$first" "$app1" "$visit1" "$step1" "$unit1" 4 "$extra" 94000000-0000-4000-8000-000000000022 500)"
  w3="$(reserve_statement "$first" "$app1" "$visit1" "$step1" "$unit1" 5 "$extra" 94000000-0000-4000-8000-000000000023 251)"
  w4="$(reserve_statement "$first" "$app1" "$visit1" "$step1" "$unit1" 5 "$extra" 94000000-0000-4000-8000-000000000024 500)"
  # Each winner fits; each loser would oversubscribe the remaining quota by one byte.
  # Leave headroom after the winner so the loser reaches the quota check.
  admin -c "update tw_identity.attachment_destinations set quota_bytes=1500 where id='$dst'"
  disposable_race workflow-cross-app-first "$d2a" "$w1" 40001 'Workflow attachment capacity exceeded'
  admin -c "update tw_identity.attachment_destinations set quota_bytes=2000 where id='$dst'"
  disposable_race workflow-cross-app-second "$w2" "$d2b" 40001 'Storage capacity exceeded'
  admin -c "update tw_identity.attachment_destinations set quota_bytes=2500 where id='$dst'"
  disposable_race workflow-cross-output-first "$outa" "$w3" 40001 'Workflow attachment capacity exceeded'
  admin -c "update tw_identity.attachment_destinations set quota_bytes=3000 where id='$dst'"
  disposable_race workflow-cross-output-second "$w4" "$outb" 40001 'Output capacity exceeded'
  admin <<SQL
begin;
$first
do \$\$declare r tw_identity.workflow_attachment_reservations%rowtype;collision uuid;begin
 if tw_identity.destination_charged_bytes('$dst') is distinct from 2750::numeric
 or (select count(*) from tw_identity.workflow_attachment_reservations where destination_id='$dst')<>5
 or (select count(*) from tw_identity.attachment_reservations where destination_id='$dst' and released_at is null)<>1
 or (select count(*) from tw_identity.approval_output_reservations where destination_id='$dst' and released_at is null)<>1
 or (select count(*) from tw_identity.workflow_attachment_reservation_receipts m join tw_identity.workflow_attachment_reservations w on w.id=m.reservation_id where w.destination_id='$dst')<>5
 or (select count(*) from tw_identity.audit a join tw_identity.workflow_attachment_reservations w on w.id=a.target_id where a.event='workflow_attachment_reserved' and w.destination_id='$dst')<>5
 or (select revision from tw_identity.workflow_visits where id='$visit1') is distinct from 6
 or (select revision from tw_identity.workflow_submission_units where id='$unit1') is distinct from 6
 or (select revision from tw_identity.workflow_step_instances where id='$step1') is distinct from 1
 or exists(select 1 from tw_identity.workflow_attachment_reservations where request_key in ('94000000-0000-4000-8000-000000000021','94000000-0000-4000-8000-000000000023'))
 or exists(select 1 from tw_identity.attachment_reservations where request_key='94000000-0000-4000-8000-000000000012')
 or exists(select 1 from tw_identity.approval_output_reservations where request_key='94000000-0000-4000-8000-000000000014')
 then raise exception 'Cross-ledger quota race invariant failed';end if;
 -- Exercise existing D3-to-D2 collision guard with valid scope and spare quota.
 -- This does not establish the reverse direction or concurrent global uniqueness.
 select * into strict r from tw_identity.workflow_attachment_reservations where request_key='94000000-0000-4000-8000-000000000024';
 for collision in select object_id from tw_identity.attachment_reservations where destination_id='$dst'
 union all select object_id from tw_identity.approval_output_reservations where destination_id='$dst' loop
  r.id:=gen_random_uuid();r.object_id:=collision;r.request_key:=gen_random_uuid();
  r.visit_revision:=6;r.submission_revision:=6;r.expected_bytes:=1;r.created_at:=clock_timestamp();r.expires_at:=r.created_at+interval '5 minutes';
  begin
   insert into tw_identity.workflow_attachment_reservations select (r).*;
   raise exception 'Cross-ledger object collision accepted';
  exception when serialization_failure then
   if sqlerrm is distinct from 'Workflow attachment object conflict' then raise;end if;
  end;
 end loop;
 if tw_identity.destination_charged_bytes('$dst') is distinct from 2750::numeric then raise exception 'Object conflict changed charge';end if;
end \$\$;
rollback;
SQL
  # Audit all three ledgers, including released historical objects, in this clone.
  # The existing fixture assertions establish the expected per-destination counts.
  local identity_audit identity_rows distinct_objects duplicate_objects cross_ledger cross_destination released_collisions
  identity_audit="$(admin -At -F '|' -f tests/sql/workflow-object-identity-audit.sql)"
  [[ "$identity_audit" =~ ^[0-9]+\|[0-9]+\|[0-9]+\|[0-9]+\|[0-9]+\|[0-9]+$ ]]
  IFS='|' read -r identity_rows distinct_objects duplicate_objects cross_ledger cross_destination released_collisions <<< "$identity_audit"
  if [[ "$identity_rows" == 0 || "$identity_rows" != "$distinct_objects" || "$duplicate_objects" != 0 || "$cross_ledger" != 0 || "$cross_destination" != 0 || "$released_collisions" != 0 ]]; then
    echo 'Global object inventory audit failed (aggregate counts only).' >&2
    return 1
  fi
  echo 'Global object inventory audit passed for the disposable clone.'
  echo 'Cross-ledger quota races and existing forward object collision checks completed.'
  echo 'Workflow reservation races completed; no storage provider was called.'
)
