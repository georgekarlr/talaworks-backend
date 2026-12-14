#!/usr/bin/env bash
# Explicit dual-journal synthetic test only; fresh private cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'This runner accepts no connection arguments.' >&2; exit 64; }
source scripts/disposable-postgres-prerequisites.sh
check_disposable_postgres_prerequisites
for cmd in timeout mkfifo mktemp; do command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 2; }; done
umask 077
work="$(mktemp -d /tmp/tw-dual.XXXXXXXX)"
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
op1=30000000-0000-4000-8000-000000000001
op2=30000000-0000-4000-8000-000000000002
op3=30000000-0000-4000-8000-000000000003
cid() { printf '40000000-0000-4000-8000-%012d' "$1"; }
pair() {
  local ns="$1" nsseq="$2" epoch="$3" obj="$4" org="$5" physical="$6" oseq="$7" kind="$8" op="$9" commit="${10}" fault="${11:-none}" revision="${12:-1}"
  printf "SELECT tw_dual_fixture.append_pair(repeat('%s',64),%s,%s,%s,'%s','%s',repeat('%s',64),%s,'%s','%s',repeat('f',64),'%s',NULL,'%s')" "$ns" "$revision" "$nsseq" "$epoch" "$obj" "$org" "$physical" "$oseq" "$kind" "$op" "$(cid "$commit")" "$fault"
}
barrier() {
  printf "SELECT tw_dual_fixture.append_pair(repeat('%s',64),1,%s,1,NULL,NULL,NULL,NULL,'begin-barrier',NULL,NULL,'%s','50000000-0000-4000-8000-%012d')" "$1" "$2" "$(cid "$3")" "$3"
}
# Fixed synthetic statements only. Wait for the first actual row-lock holder,
# then observe the second blocked by that specific backend before committing.
race() {
  local label="$1" a="$2" b="$3" fifo="$work/$1.fifo" fd ready=0 blocked=0 i
  mkfifo "$fifo"
  client -At <"$fifo" >"$work/$label.first" 2>&1 & first_pid=$!
  exec {fd}>"$fifo"
  printf "SET application_name='tw_fence_first';\nBEGIN;\n%s;\n" "$a" >&"$fd"
  for ((i=0;i<60;i++)); do
    if [[ "$(query "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='tw_fence_first' AND state='idle in transaction' AND query LIKE 'SELECT tw_dual_fixture.append_pair%')")" == t ]]; then ready=1; break; fi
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
  grep -Eq 'ERROR:[[:space:]]+40001: Stale dual fixture head' "$work/$label.second"
  echo "PASS $label"
}
race same-namespace-head "$(pair a 0 1 "$obj1" "$org1" c 0 admit "$op1" 1)" "$(pair a 0 1 "$obj2" "$org2" d 0 admit "$op2" 2)"
assert_true "SELECT (SELECT count(*) FROM tw_dual_fixture.commits)=1 AND (SELECT count(*) FROM tw_dual_fixture.namespace_events)=1 AND (SELECT count(*) FROM tw_dual_fixture.object_events)=1 AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.operations WHERE operation_id='$op2')"
# Missing either projection must fail at the deferred constraint check on commit.
for fault in missing-namespace missing-object; do
  # Feed separate commands so the append result is observed before COMMIT.
  if printf 'BEGIN;\n%s;\nCOMMIT;\n' "$(pair a 1 1 "$obj2" "$org2" d 0 admit "$op2" 3 "$fault")" | client -At >"$work/failure.log" 2>&1; then
    echo 'Incomplete pair unexpectedly committed' >&2; exit 1
  fi
  grep -Eq 'ERROR:[[:space:]]+23503:' "$work/failure.log"
  grep -Fx "$(cid 3)" "$work/failure.log" >/dev/null
  if [[ "$fault" == missing-namespace ]]; then constraint=namespace_event_required; else constraint=object_event_required; fi
  grep -F "constraint \"$constraint\"" "$work/failure.log" >/dev/null
  assert_true "SELECT NOT EXISTS(SELECT 1 FROM tw_dual_fixture.operations WHERE operation_id='$op2') AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE commit_id='$(cid 3)') AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.namespace_events WHERE commit_id='$(cid 3)') AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.object_events WHERE commit_id='$(cid 3)') AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('a',64))=4"
done
# Explicit rollback and uniqueness/identity failures leave no partial pair.
client -At -c "BEGIN; $(pair a 1 1 "$obj2" "$org2" d 0 admit "$op2" 4); ROLLBACK;" >/dev/null
expect_failure 23505 "$(pair a 1 1 "$obj2" "$org2" d 0 admit "$op1" 5)"
expect_failure 23505 "$(pair a 1 1 "$obj2" "$org2" d 0 admit "$op2" 1)"
expect_failure 42501 "$(pair a 1 1 "$obj2" "$org1" d 0 admit "$op2" 6)"
expect_failure 42501 "$(pair a 1 1 "$obj3" "$org2" e 0 admit "$op2" 7)"
expect_failure 42501 "$(pair a 1 1 "$obj2" "$org2" d 0 admit "$op2" 8 none 2)"
expect_failure 42501 "$(pair a 1 1 "$obj2" "$org2" e 0 admit "$op2" 9)"
expect_failure 40001 "$(pair a 1 1 "$obj2" "$org2" d 1 admit "$op2" 10)"
assert_true "SELECT (SELECT count(*) FROM tw_dual_fixture.commits)=1 AND (SELECT count(*) FROM tw_dual_fixture.operations)=1 AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('a',64))=4"
race barrier-vs-dispatch "$(barrier a 1 11)" "$(pair a 1 1 "$obj1" "$org1" c 1 dispatch "$op1" 12)"
expect_failure 42501 "$(pair a 2 2 "$obj1" "$org1" c 1 dispatch "$op1" 13)"
query "$(pair b 0 1 "$obj3" "$org2" e 0 admit "$op3" 14)" >/dev/null
race dispatch-vs-barrier "$(pair b 1 1 "$obj3" "$org2" e 1 dispatch "$op3" 15)" "$(barrier b 1 16)"
query "$(barrier b 2 17)" >/dev/null
query "$(pair b 3 2 "$obj3" "$org2" e 2 uncertain "$op3" 18)" >/dev/null
expect_failure 42501 "$(pair b 4 2 "$obj3" "$org2" e 3 dispatch "$op3" 19)"
expect_failure 22023 "$(pair b 4 2 "$obj3" "$org2" e 3 confirm-fenced "$op3" 20)"
# Exact commit pairing, namespace and object chronology, and total row units.
assert_true "SELECT (SELECT count(*) FROM tw_dual_fixture.commits)=6 AND (SELECT count(*) FROM tw_dual_fixture.namespace_events)=6 AND (SELECT count(*) FROM tw_dual_fixture.object_events)=4 AND (SELECT count(*) FROM tw_dual_fixture.operations)=2 AND NOT EXISTS(SELECT 1 FROM tw_dual_fixture.commits c LEFT JOIN tw_dual_fixture.namespace_events n USING(commit_id) LEFT JOIN tw_dual_fixture.object_events o USING(commit_id) WHERE n.commit_id IS NULL OR (c.object_id IS NOT NULL AND o.commit_id IS NULL) OR (c.object_id IS NULL AND o.commit_id IS NOT NULL)) AND EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE commit_id='$(cid 18)' AND kind='uncertain' AND namespace_epoch=2 AND object_epoch=1 AND namespace_sequence=4 AND object_sequence=3) AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('a',64))=6 AND (SELECT units FROM tw_dual_fixture.meter WHERE namespace_digest=repeat('b',64))=12"
echo 'PASS paired commits, deferred FK rollback, stale heads, membership, barrier order and synthetic accounting'
echo 'Synthetic rehearsal only; no operational authority or deployment approval.'
