#!/usr/bin/env bash
# Explicit admission attempt synthetic test only; fresh private cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'This runner accepts no connection arguments.' >&2; exit 64; }
source scripts/disposable-postgres-prerequisites.sh
check_disposable_postgres_prerequisites
for cmd in timeout mkfifo mktemp; do command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 2; }; done
umask 077
work="$(mktemp -d /tmp/tw-attempt.XXXXXXXX)"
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
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -l "$work/server.log" -w -t 10 start -o "-F -c listen_addresses='' -k $socket -p $port" >/dev/null
psql_local() {
  env -i PATH="$PATH" LANG=C timeout --kill-after=5s 30s psql -X -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -h "$socket" -p "$port" -U fixture "$@"
}
psql_local -d postgres -c 'CREATE DATABASE tw_dual_fencing_fixture' >/dev/null
client() { psql_local -d tw_dual_fencing_fixture "$@"; }
client -f tests/sql/workflow-dual-journal-transaction-fixture.sql >/dev/null
client -f tests/sql/workflow-admission-attempt-transaction-fixture.sql >/dev/null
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
submit() {
 local attempt="$1" ns="$2" obj="$3" org="$4" physical="$5" seq="$6"
 printf "SELECT tw_dual_fixture.submit_attempt('%s',repeat('a',64),repeat('%s',64),1,'%s','%s',repeat('%s',64),repeat('b',64),'80000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000002','%s',repeat('f',64),repeat('c',64),repeat('d',64),%s,1,1,'admit')" "$(aid "$attempt")" "$ns" "$obj" "$org" "$physical" "$(oid "$attempt")" "$seq"
}
resolve() {
 printf "SELECT tw_dual_fixture.resolve_attempt('%s',repeat('%s',64),'%s',repeat('e',64))" "$(aid "$1")" "${3:-a}" "$2"
}
lookup() { query "SELECT tw_dual_fixture.lookup_attempt('$(aid "$1")',repeat('${2:-a}',64))"; }
run() { query "$1" >/dev/null; }
# Fixed synthetic statements only. Wait for the first actual row-lock holder,
# then observe the second blocked by that specific backend before committing.
race() {
  local label="$1" a="$2" b="$3" fifo="$work/$1.fifo" fd ready=0 blocked=0 i
  mkfifo "$fifo"
  client -At <"$fifo" >"$work/$label.first" 2>&1 & first_pid=$!
  exec {fd}>"$fifo"
  printf "SET application_name='tw_fence_first';\nBEGIN;\n%s;\n" "$a" >&"$fd"
  for ((i=0;i<60;i++)); do
    if [[ "$(query "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='tw_fence_first' AND state='idle in transaction' AND query LIKE 'SELECT tw_dual_fixture.resolve_attempt%')")" == t ]]; then ready=1; break; fi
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
  if wait "$second_pid"; then echo 'Stale concurrent append succeeded' >&2; exit 1; fi
  second_pid=
  grep -Eq 'ERROR:[[:space:]]+40001: Synthetic attempt already terminal' "$work/$label.second"
  echo "PASS $label"
}
[[ "$(lookup 99)" == unknown ]]
run "$(submit 1 a "$obj1" "$org1" c 1)"
[[ "$(lookup 1)" == unknown ]]
expect_failure 23505 "$(submit 1 a "$obj1" "$org1" c 1)"
expect_failure 42501 "$(resolve 1 committed b)"
race commit-vs-tombstone "$(resolve 1 committed)" "$(resolve 1 rejected-final)"
[[ "$(lookup 1)" == committed && "$(lookup 1 b)" == unknown ]]
expect_failure 40001 "$(resolve 1 committed)"
assert_true "SELECT (SELECT count(*) FROM tw_dual_fixture.commits WHERE commit_id='$(aid 1)')=1 AND (SELECT count(*) FROM tw_dual_fixture.namespace_events WHERE commit_id='$(aid 1)')=1 AND (SELECT count(*) FROM tw_dual_fixture.object_events WHERE commit_id='$(aid 1)')=1 AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('a',64))=6"
run "$(submit 2 b "$obj3" "$org2" e 1)"
race tombstone-vs-commit "$(resolve 2 rejected-final)" "$(resolve 2 committed)"
[[ "$(lookup 2)" == rejected-final ]]
expect_failure 40001 "$(resolve 2 committed)"
# Attempt to bypass the resolver through the Phase 11 fixture function.
# Exact proposal matches but no committed terminal can coexist with tombstone.
expect_failure 23503 "SELECT tw_dual_fixture.append_pair(repeat('b',64),1,0,1,'$obj3','$org2',repeat('e',64),0,'admit','$(oid 2)',repeat('f',64),'$(aid 2)',NULL)"
assert_true "SELECT NOT EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE commit_id='$(aid 2)') AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.operations WHERE operation_id='$(oid 2)') AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('b',64))=2"
# Stale proposal fails without fabricating a rejection record.
run "$(submit 3 a "$obj2" "$org2" d 1)"
expect_failure 40001 "$(resolve 3 committed)"
[[ "$(lookup 3)" == unknown ]]
run "$(resolve 3 rejected-final)"
[[ "$(lookup 3)" == rejected-final ]]
# Durable submission survives rollback of subsequent terminal transaction.
run "$(submit 4 b "$obj3" "$org2" e 1)"
client -At -c "BEGIN; $(resolve 4 committed); ROLLBACK;" >/dev/null
[[ "$(lookup 4)" == unknown ]]
assert_true "SELECT EXISTS(SELECT 1 FROM tw_dual_fixture.attempts WHERE attempt_id='$(aid 4)') AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.terminals WHERE attempt_id='$(aid 4)') AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE commit_id='$(aid 4)') AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.operations WHERE operation_id='$(oid 4)') AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('b',64))=3"
run "$(resolve 4 rejected-final)"
# A committed terminal with no paired commit must also fail at COMMIT.
run "$(submit 5 b "$obj3" "$org2" e 1)"
expect_failure 23503 "INSERT INTO tw_dual_fixture.terminals(attempt_id,outcome,evidence_digest) VALUES('$(aid 5)','committed',repeat('e',64))"
[[ "$(lookup 5)" == unknown ]]
# Paired record without submission is forbidden, even through old fixture function.
expect_failure 23503 "SELECT tw_dual_fixture.append_pair(repeat('b',64),1,0,1,'$obj3','$org2',repeat('e',64),0,'admit','$(oid 99)',repeat('f',64),'$(aid 99)',NULL)"
assert_true "SELECT (SELECT count(*) FROM tw_dual_fixture.attempts)=5 AND (SELECT count(*) FROM tw_dual_fixture.terminals)=4 AND (SELECT count(*) FROM tw_dual_fixture.commits)=1 AND (SELECT count(*) FROM tw_dual_fixture.namespace_events)=1 AND (SELECT count(*) FROM tw_dual_fixture.object_events)=1 AND (SELECT count(*) FROM tw_dual_fixture.operations)=1 AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('a',64))=8 AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('b',64))=5"
# Regression: namespace-only barriers must not consume an unresolved
# attempt UUID, even if no terminal is written. Reject the opposite order
# as well; use the other namespace to exercise global, not local, scope.
expect_failure 23505 "SELECT tw_dual_fixture.append_pair(repeat('b',64),1,0,1,NULL,NULL,NULL,NULL,'begin-barrier',NULL,NULL,'$(aid 5)','$(oid 500)')"
[[ "$(lookup 5)" == unknown ]]
expect_failure 23505 "BEGIN; SELECT tw_dual_fixture.append_pair(repeat('b',64),1,0,1,NULL,NULL,NULL,NULL,'begin-barrier',NULL,NULL,'$(aid 98)','$(oid 501)'); $(submit 98 a "$obj2" "$org2" d 2); COMMIT;"
[[ "$(lookup 98)" == unknown ]]
assert_true "SELECT NOT EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE commit_id IN ('$(aid 5)','$(aid 98)')) AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.attempts WHERE attempt_id='$(aid 98)') AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('a',64))=8 AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('b',64))=5"
echo 'PASS synthetic terminal exclusivity, stale proposal, unknown lookup and rollback'
echo 'Synthetic admission outcome rehearsal only; no dispatch or deployment approval.'
