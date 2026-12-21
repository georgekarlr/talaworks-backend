#!/usr/bin/env bash
# Private disposable clone only. Use the identical synthetic draft and
# destination as the single-user regression. No service roles or storage calls.
run_disposable_workflow_upload_concurrency() (
  set -euo pipefail
  local fixture=tests/sql/workflow-transfer-files-regression.sql
  local actor="select admission_test.as_actor(2);" cancel claim commit_file
  [[ "$(grep -cx -- '-- BEGIN synthetic readback' "$fixture")" == 1 ]]
  { sed '/^-- BEGIN synthetic readback/,$d' "$fixture"; echo 'commit;'; } | admin

  cancel="$actor select tw_identity.workflow_retire_draft_file(org,g,app,visit,step,unit_id,file_field,3,1,3,(receipt->>'reservationId')::uuid,'cancelled',true) from admission_test.file_case;"
  claim="$actor select tw_identity.workflow_claim_upload((receipt->>'reservationId')::uuid) from admission_test.file_case;"
  disposable_race workflow-cancel-first "$cancel" "$claim" 42501 'Upload retired'

  admin <<SQL
begin;
$actor
select tw_identity.workflow_reserve_attachment(org,g,app,visit,step,unit_id,4,1,4,file_field,gen_random_uuid(),6,'text/plain',repeat('d',64))
 from admission_test.file_case;
commit;
SQL
  claim="$actor select tw_identity.workflow_claim_upload(id) from tw_identity.workflow_active_reservations;"
  cancel="$actor select tw_identity.workflow_retire_draft_file(org,g,app,visit,step,unit_id,file_field,5,1,5,(select id from tw_identity.workflow_active_reservations),'cancelled',true) from admission_test.file_case;"
  disposable_race workflow-claim-first "$claim" "$cancel" 42501 'Upload already claimed'

  admin -c "select tw_identity.workflow_mark_stored(r.id,c.attempt_id,r.object_id,'synthetic-1') from tw_identity.workflow_active_reservations r join tw_identity.workflow_upload_claims c on c.reservation_id=r.id"
  commit_file="$actor select tw_identity.workflow_commit_verified_file(r.id,r.object_id,f.attempt_id,f.generation,r.expected_bytes,r.expected_mime,r.expected_sha256,r.destination_id,r.binding_fingerprint) from tw_identity.workflow_active_reservations r join tw_identity.workflow_stored_files f on f.reservation_id=r.id;"
  disposable_race workflow-commit-repeat "$commit_file" "$commit_file" success ""
  local first second
  first="$(grep -E '^\{.*\}$' "$work/race-workflow-commit-repeat/first.log")"
  second="$(grep -E '^\{.*\}$' "$work/race-workflow-commit-repeat/second.log")"
  [[ -n "$first" && "$first" != *$'\n'* && "$first" == "$second" ]]
  admin <<'SQL'
do $$
begin
 if (select count(*) from tw_identity.workflow_upload_claims)<>1
  or (select count(*) from tw_identity.workflow_verified_files)<>1
  or (select count(*) from tw_identity.workflow_file_releases where reason='never_claimed')<>1
  or (select count(*) from tw_identity.audit where event='workflow_file_verified')<>1
  or (select tw_identity.destination_charged_bytes(storage_id) from admission_test.file_case) is distinct from 6::numeric
  or (select revision from tw_identity.workflow_submission_units where id=(select unit_id from admission_test.file_case)) is distinct from 6
 then raise exception 'Workflow upload race changed evidence or charge';end if;
end $$;
SQL
  echo 'PASS upload cancellation, claim and commit lock waits'
)
