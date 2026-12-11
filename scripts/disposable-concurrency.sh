#!/usr/bin/env bash
# Sourced only by test-disposable-postgres.sh after its TLS fixture.
# No standalone connection logic or operational grants.
# Calls the parent's admin helper, which always targets its private socket.

# Run the first statement in an open transaction, observe the second actual
# backend blocked by the first, then commit the first and check both outcomes.
# No timing-only success criteria; an absent lock or unexpected SQLSTATE fails.
disposable_race() (
  set -euo pipefail
  local label="$1" first="$2" second="$3" expected="$4" expected_message="$5" before_release="${6:-}" prepare_second="${7:-}"
  local dir="$work/race-$label" fd first_pid="" second_pid="" ready=false blocked=false status=0 i
  mkdir -m 700 "$dir"
  mkfifo -m 600 "$dir/input"
  exec {fd}<>"$dir/input"
  trap 'exec {fd}>&-; if [[ -n "$first_pid" ]]; then kill "$first_pid" 2>/dev/null || true; fi; if [[ -n "$second_pid" ]]; then kill "$second_pid" 2>/dev/null || true; fi' EXIT
  admin -At <&"$fd" >"$dir/first.log" 2>&1 &
  first_pid=$!
  printf '%s\n' 'begin;' "set local application_name='tw-race-first';" \
    "set local statement_timeout='15s';" "set local idle_in_transaction_session_timeout='20s';" \
    "$first" '\echo TW_RACE_READY' >&"$fd"
  for ((i=0;i<100;i++)); do
    if grep -Fxq TW_RACE_READY "$dir/first.log" && [[ "$(admin -Atc "select count(*) from pg_stat_activity where application_name='tw-race-first' and state='idle in transaction'")" == 1 ]]; then
      ready=true; break
    fi
    if ! kill -0 "$first_pid" 2>/dev/null; then break; fi
    sleep 0.05
  done
  if ! $ready; then cat "$dir/first.log" >&2; echo "$label: first transaction not ready" >&2; exit 1; fi
  # Prepare short-lived fixture inputs only after the first lock is ready.
  # The hook assigns second in this subshell; existing callers are unchanged.
  if [[ -n "$prepare_second" ]]; then "$prepare_second"; fi
  {
    printf '%s\n' '\set VERBOSITY verbose' 'begin;' "set local application_name='tw-race-second';" \
      "set local statement_timeout='15s';" "$second" '\echo TW_RACE_READY' 'commit;'
  } | admin -At >"$dir/second.log" 2>&1 &
  second_pid=$!
  for ((i=0;i<100;i++)); do
    if [[ "$(admin -Atc "select count(*) from pg_stat_activity s join pg_stat_activity f on f.pid=any(pg_blocking_pids(s.pid)) where s.application_name='tw-race-second' and f.application_name='tw-race-first' and s.wait_event_type='Lock'")" == 1 ]]; then
      blocked=true; break
    fi
    if ! kill -0 "$second_pid" 2>/dev/null; then break; fi
    sleep 0.05
  done
  if ! $blocked; then cat "$dir/second.log" >&2; echo "$label: no observed lock contention" >&2; exit 1; fi
  # Optional fixture hook runs only after the lock wait was observed.
  if [[ -n "$before_release" ]]; then "$before_release"; fi
  printf '%s\n' 'commit;' '\q' >&"$fd"
  wait "$first_pid" || { cat "$dir/first.log" >&2; exit 1; }
  first_pid=""
  wait "$second_pid" || status=$?
  second_pid=""
  if [[ "$expected" == success ]]; then
    if [[ "$status" != 0 ]]; then cat "$dir/second.log" >&2; exit 1; fi
    # Replays must return the very same opaque reservation, not merely succeed.
    if [[ "$label" == same-key ]] && ! diff -u "$dir/first.log" "$dir/second.log"; then exit 1; fi
  elif [[ "$status" != 3 ]] || ! grep -Fq "ERROR:  $expected: $expected_message" "$dir/second.log"; then
    cat "$dir/second.log" >&2
    echo "$label: unexpected outcome ($status)" >&2
    exit 1
  fi
  echo "Concurrent $label: observed lock wait, expected outcome verified."
)

run_disposable_concurrency() {
  local dst=60000000-0000-4000-8000-000000000001 draft=80000000-0000-4000-8000-000000000001
  local outcase=80000000-0000-4000-8000-000000000002 outdraft=a0000000-0000-4000-8000-000000000001
  local slot=70000000-0000-4000-8000-000000000001 outslot=70000000-0000-4000-8000-000000000002
  local owner applicant manager manifest reserve_output reserve_app claim approve res
  # All output functions remain ungranted. These sessions use the private
  # fixture admin with canonical synthetic claims, not a production role.
  admin <<'SQL'
begin;
update tw_identity.data_intake_gate set approval_output_enabled=true where singleton;
insert into tw_identity.group_attachment_plans(org_id,group_id,mode,destination_id,slots)
select org_id,group_id,mode,destination_id,slots from tw_identity.attachment_rule_versions;
update tw_identity.groups set status='active';
update tw_identity.attachment_destinations set quota_bytes=1024;
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id)
values ('80000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),'submitted',now(),gen_random_uuid());
insert into tw_identity.data_case_workflow(submission_id,state) values ('80000000-0000-4000-8000-000000000002','in_review');
insert into tw_identity.approval_output_drafts(id,submission_id,author_id,case_revision)
values ('a0000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',1);
commit;
SQL
  owner="set local request.jwt.claims='{\"sub\":\"00000000-0000-4000-8000-000000000001\",\"session_id\":\"10000000-0000-4000-8000-000000000001\"}';"
  applicant="set local request.jwt.claims='{\"sub\":\"00000000-0000-4000-8000-000000000002\",\"session_id\":\"10000000-0000-4000-8000-000000000002\"}';"
  manager="set local request.jwt.claims='{\"sub\":\"00000000-0000-4000-8000-000000000003\",\"session_id\":\"10000000-0000-4000-8000-000000000003\"}';"
  manifest="set local tw.runtime_destinations='[{\"destinationId\":\"$dst\",\"mode\":\"talaworks_managed\",\"fingerprint\":\"$(printf '%064d' 0 | tr 0 a)\"}]';"
  reserve_output="$owner $manifest select tw_identity.reserve_output_attachment('$outdraft',1,'$outslot','92000000-0000-4000-8000-000000000001',600,'application/pdf',repeat('b',64))->>'reservationId';"
  # Cleanup advanced the applicant draft revision to 2.
  reserve_app="$applicant $manifest select tw_identity.service_reserve_attachment('$draft',2,'$slot','92000000-0000-4000-8000-000000000002',424,'application/pdf',repeat('c',64))->>'reservationId';"
  disposable_race output-first "$reserve_output" \
    "$applicant $manifest select tw_identity.service_reserve_attachment('$draft',2,'$slot','92000000-0000-4000-8000-000000000003',500,'application/pdf',repeat('c',64));" \
    40001 "Storage capacity exceeded"
  # The replay pair starts with a fresh key, not a previously committed row.
  disposable_race same-key "$reserve_app" "$reserve_app" success ""
  # Give exactly one more byte of fixture capacity to exercise the opposite order.
  admin -c "update tw_identity.attachment_destinations set quota_bytes=1025 where id='$dst'"
  disposable_race applicant-first \
    "$applicant $manifest select tw_identity.service_reserve_attachment('$draft',2,'$slot','92000000-0000-4000-8000-000000000005',1,'application/pdf',repeat('c',64))->>'reservationId';" \
    "$owner $manifest select tw_identity.reserve_output_attachment('$outdraft',1,'$outslot','92000000-0000-4000-8000-000000000004',1,'application/pdf',repeat('b',64));" \
    40001 "Output capacity exceeded"
  admin <<'SQL'
do $$begin
 if tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>1025
 or (select count(*) from tw_identity.attachment_reservations where released_at is null)<>2
 or (select count(*) from tw_identity.approval_output_reservations where released_at is null)<>1 then raise exception 'Concurrent quota or replay invariant failed';end if;
end $$;
SQL
  res="$(admin -Atc "select id from tw_identity.approval_output_reservations where draft_id='$outdraft' and released_at is null")"
  [[ "$res" =~ ^[0-9a-f-]{36}$ ]]
  claim="$owner $manifest select tw_identity.claim_output_attachment('$outdraft','$res',1)->>'attemptId';"
  disposable_race duplicate-claim "$claim" "$claim" 40001 "Output transfer already claimed"
  # Use synthetic generation evidence; this is not a provider/scan test.
  admin <<SQL
begin;
$owner
$manifest
select tw_identity.record_output_stored(id,attempt_id,object_id,'fixture-race-generation') from tw_identity.approval_output_reservations where id='$res';
select tw_identity.commit_verified_output(draft_id,id,attempt_id,1,object_id,'fixture-race-generation',expected_bytes,expected_sha256,expected_mime) from tw_identity.approval_output_reservations where id='$res';
commit;
SQL
  approve="select tw_identity.approve_and_release_output('$outdraft',1,2,'Reviewed',true);"
  disposable_race duplicate-approval "$owner $manifest $approve" "$manager $manifest $approve" 42501 "Released outputs are immutable"
  admin <<'SQL'
do $$declare s uuid:='80000000-0000-4000-8000-000000000002';begin
 if (select count(*) from tw_identity.approval_output_releases where submission_id=s)<>1
 or (select count(*) from tw_identity.data_case_events where submission_id=s and state='approved')<>1
 or (select revision from tw_identity.data_submissions where id=s)<>2
 or not exists(select 1 from tw_identity.data_case_workflow where submission_id=s and state='approved' and decision='approved')
 or tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>1025 then raise exception 'Concurrent approval or charge invariant failed';end if;
end $$;
SQL
  echo "Disposable concurrency completed: five overlapping transaction scenarios."
}
