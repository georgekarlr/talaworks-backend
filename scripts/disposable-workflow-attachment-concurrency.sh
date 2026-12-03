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
  echo 'Workflow reservation races completed; no storage provider was called.'
)
