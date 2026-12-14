#!/usr/bin/env bash
# Synthetic checkpoint and identity test only; fresh private cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'This runner accepts no connection arguments.' >&2; exit 64; }
source scripts/disposable-postgres-prerequisites.sh
check_disposable_postgres_prerequisites
for cmd in timeout mkfifo mktemp; do command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 2; }; done
umask 077
work="$(mktemp -d /tmp/tw-checkpoint.XXXXXXXX)"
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
psql_local -d postgres -c 'CREATE DATABASE tw_checkpoint_fixture' >/dev/null
client() { psql_local -d tw_checkpoint_fixture "$@"; }
client -f tests/sql/workflow-global-checkpoint-transaction-fixture.sql >/dev/null
query() { client -At -c "$1"; }
assert_true() { [[ "$(query "$1")" == t ]] || { echo 'Fixture invariant failed' >&2; exit 1; }; }
expect_failure() {
  local state="$1" statement="$2"
  if client -At -c "$statement" >"$work/failure.log" 2>&1; then echo 'Unexpected fixture success' >&2; exit 1; fi
  grep -Eq "ERROR:[[:space:]]+$state:" "$work/failure.log"
}
uid() { printf '10000000-0000-4000-8000-%012d' "$1"; }
run() { query "$1" >/dev/null; }
reserve() { printf "SELECT tw_checkpoint_fixture.reserve_identity('%s','%s','%s',repeat('%s',64))" "$(uid "$1")" "$(uid "$2")" "$3" "$4"; }
root() { printf "SELECT tw_checkpoint_fixture.register_root('%s','%s',%s,repeat('f',64))" "$(uid "$1")" "$(uid "$2")" "$3"; }
rotate() { printf "SELECT tw_checkpoint_fixture.rotate_root('%s','%s','%s','%s',%s,repeat('f',64),'%s')" "$(uid "$1")" "$(uid "$2")" "$(uid "$3")" "$(uid "$4")" "$5" "$6"; }
dispatch() { printf "SELECT tw_checkpoint_fixture.record_dispatch_reference('%s','%s','%s',%s,repeat('f',64))" "$(uid "$1")" "$(uid "$2")" "$(uid "$3")" "$4"; }
barrier() { printf "SELECT tw_checkpoint_fixture.begin_barrier('%s','%s',%s,repeat('f',64))" "$(uid "$1")" "$(uid "$2")" "$3"; }
snapshot() { query "SELECT generation,allocation_count,snapshot_digest FROM tw_checkpoint_fixture.read_snapshot()"; }
publish() {
 local g n digest
 IFS='|' read -r g n digest <<<"$4"
 [[ "$g" =~ ^[0-9]+$ && "$n" =~ ^[0-9]+$ && "$digest" =~ ^[a-f0-9]{64}$ ]]
 printf "SELECT tw_checkpoint_fixture.publish_checkpoint(%s,repeat('%s',64),repeat('%s',64),%s,%s,'%s','%s')" "$1" "$2" "$3" "$g" "$n" "$digest" "$5"
}
lookup() { query "SELECT tw_checkpoint_fixture.lookup_checkpoint($1,repeat('$2',64))"; }
lookup_rotation() { query "SELECT tw_checkpoint_fixture.lookup_rotation('$(uid "$1")','$(uid "$2")','$(uid "$3")','$(uid "$4")')"; }
# Fixed synthetic statements only. Wait for the first actual row-lock holder,
# then observe the second blocked by that specific backend before committing.
race() {
  local label="$1" a="$2" b="$3" fifo="$work/$1.fifo" fd ready=0 blocked=0 i expected="$4"
  mkfifo "$fifo"
  client -At <"$fifo" >"$work/$label.first" 2>&1 & first_pid=$!
  exec {fd}>"$fifo"
  printf "SET application_name='tw_fence_first';\nBEGIN;\n%s;\n" "$a" >&"$fd"
  for ((i=0;i<60;i++)); do
    if [[ "$(query "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='tw_fence_first' AND state='idle in transaction' AND query LIKE 'SELECT tw_checkpoint_fixture.%')")" == t ]]; then ready=1; break; fi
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
run "$(reserve 1 1 namespace a)"
run "$(reserve 2 2 namespace b)"
race global-uuid "$(reserve 10 1 object c)" "$(reserve 10 2 object d)" 23505
race physical-alias "$(reserve 11 1 object d)" "$(reserve 12 2 object d)" 23505
run "$(reserve 13 2 object e)"
expect_failure 23503 "$(reserve 14 99 object f)"
run "$(root 1 20 0)"
run "$(root 2 21 0)"
initial="$(snapshot)"
race competing-publication "$(publish 0 0 a "$initial" none)" "$(publish 0 0 b "$initial" none)" 40001
[[ "$(lookup 1 a)" == committed-reference && "$(lookup 1 b)" == unknown ]]
# Deferred reverse projection FK must fail at transaction end, rolling back
# both root allocations, rotation group, first projection and generation.
expect_failure 23503 "$(rotate 1 30 20 22 1 missing-register)"
[[ "$(snapshot)" == "$initial" && "$(lookup_rotation 30 1 20 22)" == unknown ]]
race rotation-vs-old-dispatch "$(rotate 1 30 20 22 1 none)" "$(dispatch 1 40 20 3)" 42501
[[ "$(lookup_rotation 30 1 20 22)" == committed-reference && "$(lookup_rotation 30 1 20 23)" == unknown ]]
# Dispatch reference before retirement is retained. Neither is a real send.
race dispatch-vs-rotation "$(dispatch 1 41 22 3)" "$(rotate 1 31 22 23 3 none)" success
race competing-rotations "$(rotate 1 33 23 25 5 none)" "$(rotate 1 34 23 26 5 none)" 40001
[[ "$(lookup_rotation 33 1 23 25)" == committed-reference && "$(lookup_rotation 34 1 23 26)" == unknown ]]
race barrier-vs-rotation "$(barrier 2 50 1)" "$(rotate 2 32 21 24 1 none)" 40001
expect_failure 42501 "$(rotate 2 32 21 24 2 none)"
expect_failure 42501 "$(dispatch 2 42 21 2)"
expect_failure 42501 "$(dispatch 1 42 22 7)"
expect_failure 40001 "$(publish 1 a b "$initial" none)"
current="$(snapshot)"
race allocation-vs-publication "$(reserve 15 1 object 1)" "$(publish 1 a b "$current" none)" 40001
current="$(snapshot)"
expect_failure 40001 "$(publish 1 f b "$current" none)"
expect_failure 40001 "$(publish 1 a b "${current%|*}|$(printf '%064d' 0)" none)"
expect_failure P0001 "$(publish 1 a b "$current" after-record)"
[[ "$(lookup 2 b)" == unknown ]]
assert_true "SELECT revision=1 AND record_digest=repeat('a',64) FROM tw_checkpoint_fixture.high_water"
client -At -c "BEGIN; $(publish 1 a b "$current" none); ROLLBACK;" >/dev/null
[[ "$(lookup 2 b)" == unknown ]]
run "$(publish 1 a b "$current" none)"
[[ "$(lookup 2 b)" == committed-reference ]]
expect_failure 40001 "$(publish 1 a c "$current" none)"
expect_failure 42501 "UPDATE tw_checkpoint_fixture.checkpoints SET record_digest=repeat('f',64) WHERE revision=1"
expect_failure 42501 "DELETE FROM tw_checkpoint_fixture.claims WHERE id='$(uid 20)'"
# Direct rollback of the mutable high-water pointer, orphan revision, and
# removal of the head must fail even through the privileged fixture role.
expect_failure 23514 "UPDATE tw_checkpoint_fixture.high_water SET revision=1,record_digest=repeat('a',64)"
expect_failure 42501 "DELETE FROM tw_checkpoint_fixture.high_water"
expect_failure 23514 "INSERT INTO tw_checkpoint_fixture.checkpoints(revision,record_digest,previous_digest,generation,allocation_count,snapshot_digest) SELECT 3,repeat('c',64),repeat('b',64),generation,allocation_count,snapshot_digest FROM tw_checkpoint_fixture.read_snapshot()"
[[ "$(lookup 3 c)" == unknown ]]
assert_true "SELECT revision=2 AND record_digest=repeat('b',64) FROM tw_checkpoint_fixture.high_water"
# Controlled restart, not abrupt crash or power-loss proof.
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -m fast -w -t 10 stop >/dev/null
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -l "$work/server.log" -w -t 10 start -o "-c fsync=on -c synchronous_commit=on -c listen_addresses='' -k $socket -p $port" >/dev/null
[[ "$(snapshot)" == "$current" && "$(lookup 2 b)" == committed-reference && "$(lookup 1 a)" == committed-reference && "$(lookup_rotation 31 1 22 23)" == committed-reference ]]
expect_failure 40001 "$(publish 1 a c "$current" none)"
expect_failure 23505 "$(reserve 10 2 object f)"
assert_true "SELECT (SELECT count(*) FROM tw_checkpoint_fixture.claims)=16 AND (SELECT generation FROM tw_checkpoint_fixture.budget WHERE singleton)=16 AND (SELECT count(*) FROM tw_checkpoint_fixture.root_events)=9 AND (SELECT count(*) FROM tw_checkpoint_fixture.rotations)=3 AND (SELECT count(*) FROM tw_checkpoint_fixture.claims WHERE kind='dispatch')=1 AND (SELECT count(*) FROM tw_checkpoint_fixture.checkpoints)=3 AND (SELECT revision FROM tw_checkpoint_fixture.high_water WHERE singleton)=2"
echo 'PASS synthetic allocation, checkpoint CAS, atomic rotation and controlled restart'
echo 'Synthetic references only; no signature authority, provider I/O or deployment.'
