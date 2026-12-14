#!/usr/bin/env bash
# Explicit handoff synthetic test only; fresh private cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'This runner accepts no connection arguments.' >&2; exit 64; }
source scripts/disposable-postgres-prerequisites.sh
check_disposable_postgres_prerequisites
for cmd in timeout mkfifo mktemp; do command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 2; }; done
umask 077
work="$(mktemp -d /tmp/tw-handoff.XXXXXXXX)"
socket="$work/socket"; data="$work/data"; port=55439
mkdir "$socket"
first_pid= second_pid= started=0
clean() {
  [[ -z "$first_pid" ]] || kill "$first_pid" 2>/dev/null || true
  [[ -z "$second_pid" ]] || kill "$second_pid" 2>/dev/null || true
  if [[ "$started" == 1 ]]; then
    env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -m immediate -w -t 10 stop >/dev/null 2>&1 || { echo 'Fixture stop failed; retained private directory.' >&2; return 1; }
  fi
  rm -rf -- "$work"
}
trap clean EXIT
trap 'exit 130' INT TERM
env -i PATH="$PATH" LANG=C initdb -D "$data" -U fixture --auth-local=trust --auth-host=reject --no-locale >/dev/null
started=1
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -l "$work/server.log" -w -t 10 start -o "-c fsync=on -c synchronous_commit=on -c listen_addresses='' -k $socket -p $port" >/dev/null
psql_local() {
  env -i PATH="$PATH" LANG=C timeout --kill-after=5s 30s psql -X -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -h "$socket" -p "$port" -U fixture "$@"
}
psql_local -d postgres -c 'CREATE DATABASE tw_dual_fencing_fixture' >/dev/null
client() { psql_local -d tw_dual_fencing_fixture "$@"; }
client -f tests/sql/workflow-dual-journal-transaction-fixture.sql >/dev/null
client -f tests/sql/workflow-admission-attempt-transaction-fixture.sql >/dev/null
client -f tests/sql/workflow-dispatch-handoff-transaction-fixture.sql >/dev/null
query() { client -At -c "$1"; }
assert_true() { [[ "$(query "$1")" == t ]] || { echo 'Fixture invariant failed' >&2; exit 1; }; }
expect_failure() {
  local state="$1" statement="$2"
  if client -At -c "$statement" >"$work/failure.log" 2>&1; then echo 'Unexpected fixture success' >&2; exit 1; fi
  grep -Eq "ERROR:[[:space:]]+$state:" "$work/failure.log"
}
org1=10000000-0000-4000-8000-000000000001
org2=10000000-0000-4000-8000-000000000002
obj1=20000000-0000-4000-8000-000000000001
obj2=20000000-0000-4000-8000-000000000002
obj3=20000000-0000-4000-8000-000000000003
aid() { printf '60000000-0000-4000-8000-%012d' "$1"; }
oid() { printf '70000000-0000-4000-8000-%012d' "$1"; }
hid() { printf '90000000-0000-4000-8000-%012d' "$1"; }
owner() { printf '80000000-0000-4000-8000-%012d' "$1"; }
submit() {
 local attempt="$1" op="$2" ns="$3" obj="$4" org="$5" physical="$6" nsseq="$7" oseq="$8" kind="$9"
 printf "SELECT tw_dual_fixture.submit_attempt('%s',repeat('a',64),repeat('%s',64),1,'%s','%s',repeat('%s',64),repeat('b',64),'%s','%s','%s',repeat('f',64),repeat('c',64),repeat('d',64),%s,1,%s,'%s')" "$(aid "$attempt")" "$ns" "$obj" "$org" "$physical" "$(owner 90)" "$(owner 91)" "$(oid "$op")" "$nsseq" "$oseq" "$kind"
}
resolve() { printf "SELECT tw_dual_fixture.resolve_attempt('%s',repeat('a',64),'committed',repeat('e',64))" "$(aid "$1")"; }
run() { query "$1" >/dev/null; }
setup() {
 local op="$1" ns="$2" obj="$3" org="$4" physical="$5" nseq="$6" oseq="$7" a=$((2*$1-1)) d=$((2*$1))
 run "$(submit "$a" "$op" "$ns" "$obj" "$org" "$physical" "$nseq" "$oseq" admit)"
 run "$(resolve "$a")"
 run "$(submit "$d" "$op" "$ns" "$obj" "$org" "$physical" "$((nseq+1))" "$((oseq+1))" dispatch)"
 run "$(resolve "$d")"
}
claim() {
 printf "SELECT tw_dual_fixture.claim_handoff('%s','%s',repeat('a',64),repeat('e',64),'%s',repeat('d',64),repeat('c',64))" "$(hid "$1")" "$(aid "$2")" "$(owner "$3")"
}
marker() {
 printf "SELECT tw_dual_fixture.record_handoff_boundary('%s','%s',repeat('d',64),'possible-send',repeat('b',64),NULL,NULL)" "$(hid "$1")" "$(owner "$2")"
}
exclude() {
 printf "SELECT tw_dual_fixture.record_handoff_boundary('%s','%s',repeat('d',64),'excluded-before-send',NULL,repeat('c',64),repeat('e',64))" "$(hid "$1")" "$(owner "$2")"
}
observe() {
 local rec=NULL digest=NULL
 if [[ "$5" != none ]]; then rec="'$(oid "$5")'"; digest="repeat('$6',64)"; fi
 printf "SELECT tw_dual_fixture.observe_handoff('%s','%s',repeat('d',64),%s,'%s',%s,%s)" "$(hid "$1")" "$(owner "$2")" "$3" "$4" "$rec" "$digest"
}
lookup() { query "SELECT tw_dual_fixture.lookup_handoff('$(hid "$1")','$(owner "$2")',repeat('d',64))"; }
barrier() { printf "SELECT tw_dual_fixture.append_pair(repeat('%s',64),1,%s,1,NULL,NULL,NULL,NULL,'begin-barrier',NULL,NULL,'%s','%s')" "$1" "$2" "$(aid "$3")" "$(oid "$3")"; }
# Fixed synthetic statements only. Wait for the first actual row-lock holder,
# then observe the second blocked by that specific backend before committing.
race() {
  local label="$1" a="$2" b="$3" fifo="$work/$1.fifo" fd ready=0 blocked=0 i expected="$4"
  mkfifo "$fifo"
  client -At <"$fifo" >"$work/$label.first" 2>&1 & first_pid=$!
  exec {fd}>"$fifo"
  printf "SET application_name='tw_fence_first';\nBEGIN;\n%s;\n" "$a" >&"$fd"
  for ((i=0;i<60;i++)); do
    if [[ "$(query "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='tw_fence_first' AND state='idle in transaction' AND query LIKE 'SELECT tw_dual_fixture.%')")" == t ]]; then ready=1; break; fi
    sleep 0.1
  done
  [[ "$ready" == 1 ]] || { echo 'First append did not reach held transaction' >&2; exit 1; }
  client -At -c "SET application_name='tw_fence_second'; $b;" >"$work/$label.second" 2>&1 & second_pid=$!
  for ((i=0;i<60;i++)); do
    if [[ "$(query "SELECT EXISTS(SELECT 1 FROM pg_stat_activity s JOIN pg_stat_activity f ON f.pid=ANY(pg_blocking_pids(s.pid)) WHERE s.application_name='tw_fence_second' AND f.application_name='tw_fence_first')")" == t ]]; then blocked=1; break; fi
    sleep 0.1
  done
  [[ "$blocked" == 1 ]] || { echo 'Second transaction did not demonstrably block' >&2; exit 1; }
  printf 'COMMIT;\n' >&"$fd"
  exec {fd}>&-
  wait "$first_pid"; first_pid=
  if [[ "$expected" == success ]]; then
    wait "$second_pid"
  else
    if wait "$second_pid"; then echo 'Competing operation unexpectedly succeeded' >&2; exit 1; fi
    grep -Eq "ERROR:[[:space:]]+$expected:" "$work/$label.second"
  fi
  second_pid=
  echo "PASS $label"
}
setup 1 a "$obj1" "$org1" c 1 1
setup 2 a "$obj2" "$org2" d 3 1
setup 3 a "$obj1" "$org1" c 5 3
setup 4 a "$obj2" "$org2" d 7 3
setup 5 b "$obj3" "$org2" e 1 1
# Admission is not a dispatch. No recovered lookup grants ownership.
expect_failure 42501 "$(claim 99 1 1)"
[[ "$(lookup 99 1)" == unknown ]]
race competing-claims "$(claim 1 2 1)" "$(claim 99 2 2)" 40001
[[ "$(lookup 1 1)" == claimed-unknown && "$(lookup 99 2)" == unknown ]]
expect_failure 40001 "$(claim 1 2 1)"
expect_failure 42501 "$(marker 1 2)"
expect_failure 42501 "SELECT tw_dual_fixture.record_handoff_boundary('$(hid 1)','$(owner 1)',repeat('a',64),'possible-send',repeat('b',64),NULL,NULL)"
race exclusion-vs-marker "$(exclude 1 1)" "$(marker 1 1)" 40001
[[ "$(lookup 1 1)" == excluded-reference ]]
expect_failure 40001 "$(marker 1 1)"
expect_failure 42501 "$(observe 1 1 1 response 10 f)"
# Explicit rollback before claim persistence leaves no synthetic claim.
client -At -c "BEGIN; $(claim 2 4 1); ROLLBACK;" >/dev/null
[[ "$(lookup 2 1)" == unknown ]]
run "$(claim 2 4 1)"
race marker-vs-exclusion "$(marker 2 1)" "$(exclude 2 1)" 40001
[[ "$(lookup 2 1)" == send-unknown ]]
expect_failure 40001 "$(marker 2 1)"
run "$(observe 2 1 1 response none)"
run "$(observe 2 1 2 response 10 f)"
[[ "$(lookup 2 1)" == send-unknown ]]
expect_failure 40001 "$(observe 2 1 2 reconciliation 10 f)"
run "$(observe 2 1 3 reconciliation 10 f)"
[[ "$(lookup 2 1)" == outcome-reference ]]
run "$(observe 2 1 4 reconciliation 11 e)"
run "$(observe 2 1 5 reconciliation 10 f)"
[[ "$(lookup 2 1)" == conflict-held ]]
run "$(claim 3 6 1)"
race barrier-vs-marker "$(barrier a 8 50)" "$(marker 3 1)" 42501
[[ "$(lookup 3 1)" == claimed-unknown ]]
expect_failure 42501 "$(marker 3 1)"
expect_failure 42501 "$(claim 4 8 1)"
run "$(claim 5 10 1)"
# Marker does not advance the namespace journal. A following barrier may
# commit, but cannot erase the possible-send record.
race marker-vs-barrier "$(marker 5 1)" "$(barrier b 2 51)" success
[[ "$(lookup 5 1)" == send-unknown ]]
# Controlled durable restart: no real crash or provider call.
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -m fast -w -t 10 stop >/dev/null
started=1
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -l "$work/server.log" -w -t 10 start -o "-c fsync=on -c synchronous_commit=on -c listen_addresses='' -k $socket -p $port" >/dev/null
[[ "$(lookup 1 1)" == excluded-reference && "$(lookup 2 1)" == conflict-held && "$(lookup 3 1)" == claimed-unknown && "$(lookup 5 1)" == send-unknown ]]
expect_failure 40001 "$(claim 33 6 2)"
expect_failure 42501 "$(marker 3 1)"
run "$(exclude 3 1)"
[[ "$(lookup 3 1)" == excluded-reference ]]
expect_failure 40001 "$(claim 55 10 2)"
expect_failure 40001 "$(marker 5 1)"
expect_failure 40001 "$(exclude 5 1)"
# Namespace barrier permits later observation, not another marker.
run "$(observe 5 1 1 reconciliation none)"
[[ "$(lookup 5 1)" == send-unknown ]]
assert_true "SELECT (SELECT count(*) FROM tw_dual_fixture.handoffs)=4 AND (SELECT count(*) FROM tw_dual_fixture.handoff_boundaries)=4 AND (SELECT count(*) FROM tw_dual_fixture.handoff_observations)=6 AND (SELECT count(*) FROM tw_dual_fixture.commits)=12 AND (SELECT count(*) FROM tw_dual_fixture.operations)=5 AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('a',64))=57 AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('b',64))=16"
echo 'PASS synthetic handoff exclusivity, barrier ordering, observation conflict and controlled restart'
echo 'Synthetic records only; no actual provider send, proof of drainage or deployment approval.'
