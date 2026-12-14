#!/usr/bin/env bash
# Explicit credential lifecycle synthetic test only; fresh private cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'This runner accepts no connection arguments.' >&2; exit 64; }
source scripts/disposable-postgres-prerequisites.sh
check_disposable_postgres_prerequisites
for cmd in timeout mkfifo mktemp; do command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 2; }; done
umask 077
work="$(mktemp -d /tmp/tw-lineage.XXXXXXXX)"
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
psql_local -d postgres -c 'CREATE DATABASE tw_lineage_fixture' >/dev/null
client() { psql_local -d tw_lineage_fixture "$@"; }
client -f tests/sql/workflow-credential-lifecycle-transaction-fixture.sql >/dev/null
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
rid() { printf '30000000-0000-4000-8000-%012d' "$1"; }
req="repeat('e',64)"
proof="repeat('f',64)"
create_ns() { printf "SELECT tw_lineage_fixture.create_namespace(repeat('%s',64),repeat('%s',64))" "$1" "$2"; }
event() {
  local ns="$1" seq="$2" epoch="$3" kind="$4" rec="$5"
  shift 5
  printf "SELECT tw_lineage_fixture.append_event(repeat('%s',64),%s,%s,'%s','%s'%s)" "$ns" "$seq" "$epoch" "$kind" "$(rid "$rec")" "$*"
}
register() { event "$1" "$2" 1 register-key "$3" ",p_node_kind=>'key'"; }
admit() {
  local ns="$1" seq="$2" rec="$3" parent="$4" kind="$5" target=""
  if [[ "$kind" == writer ]]; then target=",p_object=>'$(rid 99)'"; fi
  event "$ns" "$seq" 1 admit "$rec" ",p_node_kind=>'$kind',p_parent=>'$(rid "$parent")',p_request=>$req$target"
}
step() { event "$1" "$2" "$3" "$4" "$5" ",p_request=>$req"; }
issued() { event "$1" "$2" "$3" issued "$4" ",p_request=>$req,p_outcome=>$proof"; }
never() { event "$1" "$2" "$3" never-dispatched "$4" ",p_request=>$req,p_outcome=>$proof,p_exclusion=>$proof"; }
close_token() { event "$1" "$2" "$3" close "$4" ",p_request=>$req,p_outcome=>$proof,p_drain=>$proof,p_unusable=>$proof,p_inventory=>$proof"; }
retire() { event "$1" "$2" "$3" retire-key "$4" ",p_outcome=>$proof"; }
rotate() { printf "SELECT tw_lineage_fixture.rotate_key(repeat('%s',64),%s,%s,'%s','%s',%s)" "$1" "$2" "${5:-1}" "$(rid "$3")" "$(rid "$4")" "$proof"; }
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
    if [[ "$(query "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='tw_fence_first' AND state='idle in transaction' AND query LIKE 'SELECT tw_lineage_fixture.%')")" == t ]]; then ready=1; break; fi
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
  grep -Eq 'ERROR:[[:space:]]+40001: Stale lifecycle fixture head' "$work/$label.second"
  echo "PASS $label"
}
race absent-namespace "$(create_ns a c)" "$(create_ns a c)"
expect_failure 23505 "$(create_ns b c)"
assert_true "SELECT (SELECT count(*) FROM tw_lineage_fixture.namespaces)=1 AND (SELECT count(*) FROM tw_lineage_fixture.meter)=1"
run "$(register a 0 1)"
run "$(admit a 1 2 1 account)"
run "$(step a 2 1 dispatch 2)"
run "$(step a 3 1 uncertain 2)"
run "$(admit a 4 3 1 account)"
# Second rotation insert duplicates old root; retirement and meter must roll back.
expect_failure 23505 "$(rotate a 5 1 1)"
assert_true "SELECT tw_lineage_fixture.latest('$(rid 1)')='register-key' AND (SELECT count(*) FROM tw_lineage_fixture.events WHERE namespace_digest=repeat('a',64))=5 AND (SELECT units FROM tw_lineage_fixture.meter WHERE namespace_digest=repeat('a',64))=8"
race rotation-vs-dispatch "$(rotate a 5 1 4)" "$(step a 5 1 dispatch 3)"
expect_failure 42501 "$(step a 7 1 dispatch 3)"
# An old in-flight authorization may still issue a token after rotation.
run "$(issued a 7 1 2)"
expect_failure 42501 "$(admit a 8 5 2 bucket-upload)"
run "$(never a 8 1 3)"
run "$(close_token a 9 1 2)"
assert_true "SELECT tw_lineage_fixture.latest('$(rid 1)')='retire-key' AND tw_lineage_fixture.latest('$(rid 4)')='register-key' AND tw_lineage_fixture.latest('$(rid 2)')='close' AND tw_lineage_fixture.latest('$(rid 3)')='never-dispatched' AND (SELECT count(*) FROM tw_lineage_fixture.events WHERE namespace_digest=repeat('a',64))=10 AND (SELECT units FROM tw_lineage_fixture.meter WHERE namespace_digest=repeat('a',64))=14"
run "$(create_ns b d)"
run "INSERT INTO tw_lineage_fixture.objects VALUES('$(rid 99)',repeat('b',64))"
run "$(register b 0 10)"
run "$(admit b 1 11 10 account)"
run "$(step b 2 1 dispatch 11)"
run "$(issued b 3 1 11)"
run "$(admit b 4 12 11 bucket-upload)"
run "$(step b 5 1 dispatch 12)"
run "$(issued b 6 1 12)"
run "$(admit b 7 13 12 writer)"
run "$(admit b 8 14 11 bucket-upload)"
run "$(step b 9 1 dispatch 14)"
race barrier-vs-dispatch "$(event b 10 1 begin-barrier 90)" "$(step b 10 1 dispatch 13)"
expect_failure 42501 "$(step b 11 2 dispatch 13)"
expect_failure 40001 "$(rotate b 11 10 15)"
expect_failure 42501 "$(rotate b 11 10 15 2)"
# Late bucket token observation remains outstanding in closing epoch.
run "$(issued b 11 2 14)"
expect_failure 42501 "$(close_token b 12 2 12)"
expect_failure 42501 "$(close_token b 12 2 11)"
expect_failure 42501 "$(event b 12 2 close 14 ",p_request=>$req,p_outcome=>$proof,p_drain=>$proof,p_inventory=>$proof")"
run "$(never b 12 2 13)"
run "$(close_token b 13 2 12)"
run "$(close_token b 14 2 14)"
run "$(close_token b 15 2 11)"
run "$(retire b 16 2 10)"
assert_true "SELECT (SELECT count(*) FROM tw_lineage_fixture.events WHERE namespace_digest=repeat('b',64))=17 AND (SELECT units FROM tw_lineage_fixture.meter WHERE namespace_digest=repeat('b',64))=22 AND NOT EXISTS(SELECT 1 FROM tw_lineage_fixture.nodes n WHERE namespace_digest=repeat('b',64) AND ((kind='key' AND tw_lineage_fixture.latest(record_id) IS DISTINCT FROM 'retire-key') OR (kind<>'key' AND coalesce(tw_lineage_fixture.latest(record_id),'') NOT IN ('close','never-dispatched')))) AND EXISTS(SELECT 1 FROM tw_lineage_fixture.events WHERE record_id='$(rid 14)' AND kind='issued' AND epoch=2) AND NOT EXISTS(SELECT 1 FROM tw_lineage_fixture.events WHERE record_id='$(rid 13)' AND kind='dispatch')"
echo 'PASS synthetic creation, rotation rollback, late issuance and descendant closure'
echo 'Synthetic lifecycle rehearsal only; no operational authority or deployment approval.'
