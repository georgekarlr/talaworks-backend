#!/usr/bin/env bash
# Explicit synthetic test only. Fresh private cluster, no existing DB or credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'This runner accepts no connection arguments.' >&2; exit 64; }
source scripts/disposable-postgres-prerequisites.sh
check_disposable_postgres_prerequisites
for cmd in timeout mkfifo mktemp; do command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 2; }; done
umask 077
work="$(mktemp -d /tmp/tw-fence.XXXXXXXX)"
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
psql_local -d postgres -c 'CREATE DATABASE tw_fencing_fixture' >/dev/null
client() { psql_local -d tw_fencing_fixture "$@"; }
client -f tests/sql/workflow-writer-fencing-transaction-fixture.sql >/dev/null
query() { client -At -c "$1"; }
assert_true() { [[ "$(query "$1")" == t ]] || { echo 'Fixture invariant failed' >&2; exit 1; }; }
expect_failure() {
  local state="$1" statement="$2"
  if client -At -c "$statement" >"$work/failure.log" 2>&1; then echo 'Unexpected fixture success' >&2; exit 1; fi
  if ! grep -Eq "ERROR:[[:space:]]+$state:" "$work/failure.log"; then
    printf 'Expected SQLSTATE %s; actual synthetic fixture error:\n' "$state" >&2
    cat "$work/failure.log" >&2
    exit 1
  fi
}
org1=10000000-0000-4000-8000-000000000001
org2=10000000-0000-4000-8000-000000000002
obj1=20000000-0000-4000-8000-000000000001
obj2=20000000-0000-4000-8000-000000000002
obj3=20000000-0000-4000-8000-000000000003
alias=20000000-0000-4000-8000-000000000004
obj5=20000000-0000-4000-8000-000000000005
op1=30000000-0000-4000-8000-000000000001
op2=30000000-0000-4000-8000-000000000002
op3=30000000-0000-4000-8000-000000000003
op4=30000000-0000-4000-8000-000000000004
fence=40000000-0000-4000-8000-000000000001
fence2=40000000-0000-4000-8000-000000000002
append() {
  printf "SELECT tw_fencing_fixture.append_event('%s','%s',repeat('%s',64),%s,%s,'%s','%s',%s)" "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8"
}
digest="repeat('e',64)"
# Fixed synthetic statements only. Wait for the first actual row-lock holder,
# then observe the second blocked by that specific backend before committing.
race() {
  local label="$1" a="$2" b="$3" fifo="$work/$1.fifo" fd ready=0 blocked=0 i
  mkfifo "$fifo"
  client -At <"$fifo" >"$work/$label.first" 2>&1 & first_pid=$!
  exec {fd}>"$fifo"
  printf "SET application_name='tw_fence_first';\nBEGIN;\n%s;\n" "$a" >&"$fd"
  for ((i=0;i<60;i++)); do
    if [[ "$(query "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='tw_fence_first' AND state='idle in transaction' AND query LIKE 'SELECT tw_fencing_fixture.append_event%')")" == t ]]; then ready=1; break; fi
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
  grep -Eq 'ERROR:[[:space:]]+40001: Stale fixture head' "$work/$label.second"
  echo "PASS $label"
}
race same-head "$(append "$obj1" "$org1" a 0 1 admit "$op1" "$digest")" "$(append "$obj1" "$org1" a 0 1 admit "$op2" "$digest")"
assert_true "SELECT (SELECT count(*) FROM tw_fencing_fixture.events WHERE object_id='$obj1')=1 AND NOT EXISTS(SELECT 1 FROM tw_fencing_fixture.operations WHERE operation_id='$op2')"
query "$(append "$obj2" "$org1" b 0 1 admit "$op2" "$digest")" >/dev/null
race fence-vs-dispatch "$(append "$obj2" "$org1" b 1 1 begin-fence "$fence" NULL)" "$(append "$obj2" "$org1" b 1 1 dispatch "$op2" "$digest")"
expect_failure 42501 "$(append "$obj2" "$org1" b 2 2 dispatch "$op2" "$digest")"
assert_true "SELECT (SELECT count(*) FROM tw_fencing_fixture.events WHERE object_id='$obj2')=2 AND NOT EXISTS(SELECT 1 FROM tw_fencing_fixture.events WHERE object_id='$obj2' AND kind='dispatch')"
# Duplicate operation after new scope insertion must roll back scope and meter.
expect_failure 23505 "$(append "$obj3" "$org2" c 0 1 admit "$op1" "$digest")"
assert_true "SELECT NOT EXISTS(SELECT 1 FROM tw_fencing_fixture.scopes WHERE object_id='$obj3') AND (SELECT units FROM tw_fencing_fixture.meter WHERE org_id='$org2')=0"
expect_failure 23505 "$(append "$alias" "$org2" a 0 1 admit "$op3" "$digest")"
expect_failure 42501 "$(append "$obj3" "$org1" c 0 1 admit "$op3" "$digest")"
assert_true "SELECT NOT EXISTS(SELECT 1 FROM tw_fencing_fixture.scopes WHERE object_id='$alias') AND (SELECT units FROM tw_fencing_fixture.meter WHERE org_id='$org2')=0"
client -At -c "BEGIN; $(append "$obj3" "$org2" c 0 1 admit "$op3" "$digest"); ROLLBACK;" >/dev/null
assert_true "SELECT NOT EXISTS(SELECT 1 FROM tw_fencing_fixture.scopes WHERE object_id='$obj3') AND NOT EXISTS(SELECT 1 FROM tw_fencing_fixture.operations WHERE operation_id='$op3') AND (SELECT units FROM tw_fencing_fixture.meter WHERE org_id='$org2')=0"
query "$(append "$obj5" "$org2" d 0 1 admit "$op4" "$digest")" >/dev/null
race dispatch-vs-fence "$(append "$obj5" "$org2" d 1 1 dispatch "$op4" "$digest")" "$(append "$obj5" "$org2" d 1 1 begin-fence "$fence2" NULL)"
query "$(append "$obj5" "$org2" d 2 1 begin-fence "$fence2" NULL)" >/dev/null
query "$(append "$obj5" "$org2" d 3 2 uncertain "$op4" "$digest")" >/dev/null
expect_failure 42501 "$(append "$obj5" "$org2" d 4 2 dispatch "$op4" "$digest")"
expect_failure 22023 "$(append "$obj5" "$org2" d 4 2 confirm-fenced "$op4" "$digest")"
assert_true "SELECT (SELECT count(*) FROM tw_fencing_fixture.events WHERE object_id='$obj5')=4 AND EXISTS(SELECT 1 FROM tw_fencing_fixture.events WHERE operation_id='$op4' AND kind='uncertain' AND epoch=2) AND (SELECT units FROM tw_fencing_fixture.meter WHERE org_id='$org2')=7 AND (SELECT units FROM tw_fencing_fixture.meter WHERE org_id='$org1')=8"
echo 'PASS synthetic uniqueness, cross-tenant rejection, rollback, uncertainty and meter invariants'
echo 'Synthetic journal rehearsal only; no real authority or deployment approval.'
