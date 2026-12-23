#!/usr/bin/env bash
# Synthetic checkpoint and identity test only; fresh private cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'This runner accepts no connection arguments.' >&2; exit 64; }
source scripts/disposable-postgres-prerequisites.sh
check_disposable_postgres_prerequisites
# The canonical vector/recovery helper uses built-in Node type stripping only.
command -v node >/dev/null || { echo 'Missing supported Node runtime' >&2; exit 2; }
node -e 'const [a,b,c]=process.versions.node.split(".").map(Number);if(a<22||(a===22&&b<18))process.exit(2)' || { echo 'Node >=22.18.0 required for canonical vector rehearsal' >&2; exit 2; }
# Restore is logical and local; require the same major dump version.
[[ "$(env -i PATH="$PATH" LANG=C pg_dump --version)" =~ ^pg_dump[[:space:]]+\(PostgreSQL\)[[:space:]]+16\. ]] || { echo 'Expected PostgreSQL 16 pg_dump' >&2; exit 2; }
for cmd in timeout mkfifo mktemp; do command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 2; }; done
node --experimental-strip-types --check scripts/disposable-checkpoint-publication-vector.ts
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
  local label="$1" a="$2" b="$3" fifo="$work/$1.fifo" fd ready=0 blocked=0 i expected="$4" prefix="${5:-tw_checkpoint_fixture}"
  mkfifo "$fifo"
  client -At <"$fifo" >"$work/$label.first" 2>&1 & first_pid=$!
  exec {fd}>"$fifo"
  printf "SET application_name='tw_fence_first';\nBEGIN;\n%s;\n" "$a" >&"$fd"
  for ((i=0;i<60;i++)); do
    if [[ "$(query "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='tw_fence_first' AND state='idle in transaction' AND query LIKE 'SELECT $prefix.%')")" == t ]]; then ready=1; break; fi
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
# Phase 33: extend the verified baseline; keep earlier assertions unchanged.
client -f tests/sql/workflow-checkpoint-publication-transaction-fixture.sql >/dev/null
# Build fixed synthetic record/proposal bytes in Phase 28 field order.
# SQL only supplies exact strings; signatures are placeholders.
sql_publication_vector() {
 local attempt="$1" rev="$2" predecessor="$3" tag="$4" snap="$5" g n digest
 IFS='|' read -r g n digest <<<"$snap"
 [[ "$g" =~ ^[0-9]+$ && "$n" =~ ^[0-9]+$ && "$digest" =~ ^[a-f0-9]{64}$ && "$predecessor" =~ ^[a-f0-9]{64}$ ]]
 query "WITH m AS (SELECT format('[\"checkpoint-signing-v1\",{\"streamId\":\"$(uid 900)\",\"issuerId\":\"$(uid 901)\",\"revision\":%s,\"previousDigest\":\"%s\",\"registryCount\":%s,\"registryHead\":\"%s\",\"namespaces\":[],\"issuedAt\":100000,\"expiresAt\":120000}]',$rev,'$predecessor',$n,'$digest') AS msg), r AS (SELECT '[\"checkpoint-record-v1\",'||to_json(msg)::text||',\"'||repeat('$tag',128)||'\"]' AS bytes FROM m), d AS (SELECT bytes,encode(sha256(convert_to(bytes,'UTF8')),'hex') AS digest FROM r), p AS (SELECT bytes,digest,format('[\"checkpoint-publication-attempt-v1\",{\"attemptId\":\"$(uid "$attempt")\",\"streamId\":\"$(uid 900)\",\"issuerId\":\"$(uid 901)\",\"expectedRevision\":%s,\"expectedCheckpointDigest\":\"%s\",\"candidateRevision\":%s,\"candidateDigest\":\"%s\",\"registryCount\":%s,\"registryHead\":\"%s\",\"snapshotGeneration\":%s,\"snapshotDigest\":\"%s\",\"issuedAt\":100000,\"expiresAt\":120000}]',$((rev-1)),'$predecessor',$rev,digest,$n,'$digest',$g,'$digest') AS proposal FROM d) SELECT encode(convert_to(proposal,'UTF8'),'hex'),encode(convert_to(bytes,'UTF8'),'hex'),encode(sha256(convert_to(proposal,'UTF8')),'hex'),digest FROM p"
}
# Compare independently generated SQL and actual TypeScript contract bytes.
# The bytes submitted below come from TypeScript, not SQL reserialization.
publication_vector() {
 local sql_vector ts_vector
 sql_vector="$(sql_publication_vector "$@")" || { echo 'Synthetic SQL vector generation failed' >&2; return 1; }
 ts_vector="$(node --experimental-strip-types scripts/disposable-checkpoint-publication-vector.ts vector "$@")" || { echo 'TypeScript vector generation failed' >&2; return 1; }
 [[ "$sql_vector" == "$ts_vector" ]] || { echo 'Canonical TypeScript/SQL vector mismatch' >&2; return 1; }
 printf '%s\n' "$ts_vector"
}
submission() {
 local attempt="$1" rev="$2" predecessor="$3" snap="$4" vector="$5" g n digest p r pd rd
 IFS='|' read -r g n digest <<<"$snap"
 IFS='|' read -r p r pd rd <<<"$vector"
 [[ "$p" =~ ^[a-f0-9]+$ && "$r" =~ ^[a-f0-9]+$ && "$pd" =~ ^[a-f0-9]{64}$ && "$rd" =~ ^[a-f0-9]{64}$ ]]
 printf "SELECT tw_checkpoint_fixture.submit_publication('%s',decode('%s','hex'),decode('%s','hex'),%s,'%s',%s,%s,'%s',100000,120000)" "$(uid "$attempt")" "$p" "$r" "$rev" "$predecessor" "$g" "$n" "$digest"
}
publish_attempt() { printf "SELECT tw_checkpoint_fixture.publish_attempt('%s','%s',%s,'%s')" "$(uid "$1")" "$2" "$3" "$4"; }
recover_attempt() { query "SELECT tw_checkpoint_fixture.lookup_publication('$(uid "$1")','$2','$3')"; }
evidence() { query "SELECT encode(sha256(convert_to('[\"checkpoint-publication-committed-reference-v1\",\"$1\",\"$2\"]','UTF8')),'hex')"; }
prev="$(printf 'b%.0s' {1..64})"
v1="$(publication_vector 101 3 "$prev" a "$current")"
v2="$(publication_vector 102 3 "$prev" b "$current")"
v3="$(publication_vector 103 3 "$prev" c "$current")"
IFS='|' read -r p1 r1 pd1 rd1 <<<"$v1"
IFS='|' read -r p2 r2 pd2 rd2 <<<"$v2"
IFS='|' read -r p3 r3 pd3 rd3 <<<"$v3"
# Tamper exact record bytes while keeping the proposal; reject mismatched hash.
expect_failure 22023 "$(submission 101 3 "$prev" "$current" "$p1|$r2|$pd1|$rd1")"
# Namespace/object/credential claims and publication attempt UUIDs cannot alias.
v_collision="$(publication_vector 10 3 "$prev" a "$current")"
expect_failure 23505 "$(submission 10 3 "$prev" "$current" "$v_collision")"
[[ "$(query "$(submission 101 3 "$prev" "$current" "$v1")")" == "$pd1" ]]
[[ "$(query "$(submission 102 3 "$prev" "$current" "$v2")")" == "$pd2" ]]
[[ "$(query "$(submission 103 3 "$prev" "$current" "$v3")")" == "$pd3" ]]
expect_failure 23505 "$(submission 101 3 "$prev" "$current" "$v1")"
expect_failure 23505 "$(reserve 101 1 object 2)"
expect_failure 42501 "$(publish_attempt 101 "$pd2" 110000 none)"
expect_failure 42501 "$(publish_attempt 101 "$pd1" 120000 none)"
expect_failure P0001 "$(publish_attempt 103 "$pd3" 110000 after-record)"
[[ "$(recover_attempt 103 "$pd3" "$rd3")" == unknown ]]
assert_true "SELECT revision=2 FROM tw_checkpoint_fixture.high_water"
# An actual competing attempt race: exactly one publishes.
race canonical-publication "$(publish_attempt 101 "$pd1" 110000 none)" "$(publish_attempt 102 "$pd2" 110000 none)" 40001
[[ "$(recover_attempt 101 "$pd1" "$rd1")" == "$(evidence "$pd1" "$rd1")" && "$(recover_attempt 102 "$pd2" "$rd2")" == unknown ]]
[[ "$(recover_attempt 101 "$pd2" "$rd1")" == unknown && "$(recover_attempt 101 "$pd1" "$rd2")" == unknown ]]
# A later snapshot allocation invalidates a submitted candidate.
v4="$(publication_vector 104 4 "$rd1" d "$current")"
IFS='|' read -r p4 r4 pd4 rd4 <<<"$v4"
run "$(submission 104 4 "$rd1" "$current" "$v4")"
race canonical-allocation-vs-publication "$(reserve 16 1 object 3)" "$(publish_attempt 104 "$pd4" 110000 none)" 40001
[[ "$(recover_attempt 104 "$pd4" "$rd4")" == unknown ]]
current2="$(snapshot)"
v5="$(publication_vector 105 4 "$rd1" e "$current2")"
IFS='|' read -r p5 r5 pd5 rd5 <<<"$v5"
run "$(submission 105 4 "$rd1" "$current2" "$v5")"
# A separate explicitly rolled-back transaction never creates a receipt.
client -At -c "BEGIN; $(publish_attempt 105 "$pd5" 110000 none); ROLLBACK;" >/dev/null
[[ "$(recover_attempt 105 "$pd5" "$rd5")" == unknown ]]
# New test-only attempt, not automatic retry of the unknown submission.
v6="$(publication_vector 106 4 "$rd1" f "$current2")"
IFS='|' read -r p6 r6 pd6 rd6 <<<"$v6"
run "$(submission 106 4 "$rd1" "$current2" "$v6")"
run "$(publish_attempt 106 "$pd6" 110000 none)"
expect_failure 42501 "UPDATE tw_checkpoint_fixture.publication_attempts SET canonical_record=decode('00','hex') WHERE attempt_id='$(uid 101)'"
expect_failure 40001 "$(publish_attempt 101 "$pd1" 110000 none)"
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -m fast -w -t 10 stop >/dev/null
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -l "$work/server.log" -w -t 10 start -o "-c fsync=on -c synchronous_commit=on -c listen_addresses='' -k $socket -p $port" >/dev/null
[[ "$(recover_attempt 101 "$pd1" "$rd1")" == "$(evidence "$pd1" "$rd1")" && "$(recover_attempt 106 "$pd6" "$rd6")" == "$(evidence "$pd6" "$rd6")" && "$(recover_attempt 103 "$pd3" "$rd3")" == unknown && "$(recover_attempt 105 "$pd5" "$rd5")" == unknown ]]
assert_true "SELECT (SELECT count(*) FROM tw_checkpoint_fixture.publication_attempts)=6 AND (SELECT count(*) FROM tw_checkpoint_fixture.checkpoints)=5 AND (SELECT revision FROM tw_checkpoint_fixture.high_water)=4 AND (SELECT encode(canonical_record,'hex') FROM tw_checkpoint_fixture.publication_attempts WHERE attempt_id='$(uid 101)')='$r1'"
echo 'PASS synthetic canonical publication bytes, attempt CAS, historical recovery and controlled restart'
# Read exact persisted proposal/record bytes, not JSON reconstructions.
assert_persisted_vector() {
 local attempt="$1" expected="$2" actual
 actual="$(query "SELECT encode(proposal_bytes,'hex'),encode(canonical_record,'hex'),proposal_digest,record_digest FROM tw_checkpoint_fixture.publication_attempts WHERE attempt_id='$(uid "$attempt")'")"
 [[ "$actual" == "$expected" ]] || { echo 'Persisted TypeScript vector mismatch' >&2; return 1; }
}
assert_ts_recovery() {
 local attempt="$1" rev="$2" predecessor="$3" tag="$4" snap="$5" pd="$6" rd="$7" expected="$8" lookup_result reviewed
 lookup_result="$(recover_attempt "$attempt" "$pd" "$rd")" || { echo 'Synthetic recovery lookup failed' >&2; return 1; }
 reviewed="$(node --experimental-strip-types scripts/disposable-checkpoint-publication-vector.ts recover "$attempt" "$rev" "$predecessor" "$tag" "$snap" "$lookup_result")" || { echo 'TypeScript recovery replay failed' >&2; return 1; }
 [[ "$reviewed" == "$expected" ]] || { echo 'TypeScript recovery reference mismatch' >&2; return 1; }
}
assert_persisted_vector 101 "$v1"
assert_persisted_vector 102 "$v2"
assert_persisted_vector 103 "$v3"
assert_persisted_vector 104 "$v4"
assert_persisted_vector 105 "$v5"
assert_persisted_vector 106 "$v6"
assert_ts_recovery 101 3 "$prev" a "$current" "$pd1" "$rd1" committed-reference
assert_ts_recovery 102 3 "$prev" b "$current" "$pd2" "$rd2" unknown
assert_ts_recovery 103 3 "$prev" c "$current" "$pd3" "$rd3" unknown
assert_ts_recovery 104 4 "$rd1" d "$current" "$pd4" "$rd4" unknown
assert_ts_recovery 105 4 "$rd1" e "$current2" "$pd5" "$rd5" unknown
assert_ts_recovery 106 4 "$rd1" f "$current2" "$pd6" "$rd6" committed-reference
# A structurally valid but wrong digest cannot establish a committed reference.
[[ "$(node --experimental-strip-types scripts/disposable-checkpoint-publication-vector.ts recover 101 3 "$prev" a "$current" "$(printf '%064d' 0)")" == unknown ]]
echo 'PASS TypeScript canonical bytes, persisted vectors and post-restart recovery replay'
# A separate signed genesis stream; never extend the placeholder-signature chain.
node --experimental-strip-types --check scripts/disposable-signed-checkpoint-publication.ts
client -f tests/sql/workflow-signed-checkpoint-publication-fixture.sql >/dev/null
signed_vector="$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts prepare "$work/signed-input.json")"
IFS='|' read -r sid stream issuer key genesis n registry_head snap issued expires clock pp rr pd rd <<<"$signed_vector"
# Generate the witness bundle in a separate restricted child before the
# signed stream is initialized. The probe is outside its read allowlist.
printf 'private fixture probe\n' >"$work/witness-denied-probe"
node --experimental-strip-types scripts/disposable-checkpoint-witness.ts "$work/signed-input.json" "$work/signed-input.json.next" "$work/signed-input.json.witness" "$work/witness-denied-probe"
[[ "$(cat "$work/witness-denied-probe")" == 'private fixture probe' ]]
echo 'PASS separate witness process, restricted filesystem and child-process access'
# Independent ephemeral witness pin captured before signed stream initialization.
witness_pin="$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts witness-pin "$work/signed-input.json.witness")"
IFS='|' read -r witness_id witness_key <<<"$witness_pin"
[[ "$witness_id" == "$(uid 903)" && "$witness_key" =~ ^302a300506032b6570032100[a-f0-9]{64}$ && "$witness_key" != "$key" ]]
[[ "$sid" == "$(uid 950)" && "$stream" == "$(uid 900)" && "$issuer" == "$(uid 901)" && "$key" =~ ^302a300506032b6570032100[a-f0-9]{64}$ && "$genesis" =~ ^[a-f0-9]{64}$ && "$n" =~ ^[0-9]+$ && "$registry_head" =~ ^[a-f0-9]{64}$ && "$snap" =~ ^[a-f0-9]{64}$ && "$issued" =~ ^[0-9]+$ && "$expires" =~ ^[0-9]+$ && "$clock" =~ ^[0-9]+$ && "$pp" =~ ^[a-f0-9]+$ && "$rr" =~ ^[a-f0-9]+$ && "$pd" =~ ^[a-f0-9]{64}$ && "$rd" =~ ^[a-f0-9]{64}$ ]]
run "BEGIN; INSERT INTO tw_signed_fixture.anchor VALUES(true,'$stream','$issuer','$key','$genesis',$n,'$registry_head','$snap',1); INSERT INTO tw_signed_fixture.head VALUES(true,0,'$genesis'); COMMIT;"
snapshot1_hex="$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts materialize "$work/signed-input.json")"
[[ "$snapshot1_hex" =~ ^[a-f0-9]+$ ]]
expect_failure 23514 "SELECT tw_signed_fixture.register_snapshot(1,$n,'$registry_head','$snap',decode('00','hex'))"
run "SELECT tw_signed_fixture.register_snapshot(1,$n,'$registry_head','$snap',decode('$snapshot1_hex','hex'))"
run "INSERT INTO tw_signed_fixture.attempts(attempt_id,proposal_bytes,canonical_record,issued_at,expires_at) VALUES('$sid',decode('$pp','hex'),decode('$rr','hex'),$issued,$expires)"
assert_true "SELECT proposal_digest='$pd' AND record_digest='$rd' FROM tw_signed_fixture.attempts WHERE attempt_id='$sid'"
signed_lookup() { query "SELECT tw_signed_fixture.lookup('$sid','$1','$2')"; }
[[ "$(signed_lookup "$pd" "$rd")" == unknown ]]
expect_failure 42501 "SELECT tw_signed_fixture.publish('$sid',repeat('0',64),$clock)"
expect_failure 42501 "SELECT tw_signed_fixture.publish('$sid','$pd',$expires)"
expect_failure P0001 "SELECT tw_signed_fixture.publish('$sid','$pd',$clock,true)"
[[ "$(signed_lookup "$pd" "$rd")" == unknown ]]
assert_true "SELECT revision=0 AND record_digest='$genesis' FROM tw_signed_fixture.head"
run "SELECT tw_signed_fixture.publish('$sid','$pd',$clock)"
expect_failure 40001 "SELECT tw_signed_fixture.publish('$sid','$pd',$clock)"
expect_failure 42501 "UPDATE tw_signed_fixture.anchor SET public_key=repeat('0',88)"
expect_failure 42501 "UPDATE tw_signed_fixture.attempts SET canonical_record=decode('00','hex')"
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -m fast -w -t 10 stop >/dev/null
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -l "$work/server.log" -w -t 10 start -o "-c fsync=on -c synchronous_commit=on -c listen_addresses='' -k $socket -p $port" >/dev/null
persisted="$(query "SELECT encode(proposal_bytes,'hex'),encode(canonical_record,'hex'),proposal_digest,record_digest FROM tw_signed_fixture.attempts WHERE attempt_id='$sid'")"
IFS='|' read -r stored_proposal stored_record stored_pd stored_rd <<<"$persisted"
[[ "$stored_proposal|$stored_record|$stored_pd|$stored_rd" == "$pp|$rr|$pd|$rd" ]]
receipt="$(signed_lookup "$pd" "$rd")"
[[ "$receipt" =~ ^[a-f0-9]{64}$ && "$(signed_lookup "$pd" "$(printf '%064d' 0)")" == unknown ]]
[[ "$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts recover "$work/signed-input.json" "$stored_proposal" "$stored_record" "$receipt")" == committed-reference ]]
assert_true "SELECT revision=1 AND record_digest='$rd' FROM tw_signed_fixture.head"
query "SELECT tw_signed_fixture.read_inventory()" >"$work/inventory-first.json"
echo 'PASS signed full mixed-lane manifest, independent genesis pin and post-restart signature verification'
# Phase 37: advance with a second fully reviewed signed revision.
first_record="$stored_record"; first_pd="$pd"; first_rd="$rd"; first_sid="$sid"
next_input="$work/signed-input.json.next"
next_vector="$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts next "$next_input" "$(uid 951)" 2)"
loser_vector="$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts next "$next_input" "$(uid 952)" 2)"
IFS='|' read -r sid2 stream2 issuer2 key2 prev2 count2 head2 snap2 issued2 expires2 clock2 pp2 rr2 pd2 rd2 <<<"$next_vector"
IFS='|' read -r sid3 stream3 issuer3 key3 prev3 count3 head3 snap3 issued3 expires3 clock3 pp3 rr3 pd3 rd3 <<<"$loser_vector"
[[ "$sid2" == "$(uid 951)" && "$sid3" == "$(uid 952)" && "$stream2" == "$stream" && "$issuer2" == "$issuer" && "$key2" == "$key" && "$prev2" == "$first_rd" && "$count2" =~ ^[0-9]+$ && "$count2" == "$((n+2))" && "$head2" =~ ^[a-f0-9]{64}$ && "$snap2" =~ ^[a-f0-9]{64}$ && "$issued2" =~ ^[0-9]+$ && "$expires2" =~ ^[0-9]+$ && "$clock2" =~ ^[0-9]+$ && "$pp2" =~ ^[a-f0-9]+$ && "$rr2" =~ ^[a-f0-9]+$ && "$pd2" =~ ^[a-f0-9]{64}$ && "$rd2" =~ ^[a-f0-9]{64}$ ]]
[[ "$stream3|$issuer3|$key3|$prev3|$count3|$head3|$snap3|$issued3|$expires3|$clock3|$rr3|$rd3" == "$stream2|$issuer2|$key2|$prev2|$count2|$head2|$snap2|$issued2|$expires2|$clock2|$rr2|$rd2" && "$pp3" =~ ^[a-f0-9]+$ && "$pd3" =~ ^[a-f0-9]{64}$ && "$pd3" != "$pd2" ]]
snapshot2_hex="$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts materialize "$next_input")"
[[ "$snapshot2_hex" =~ ^[a-f0-9]+$ ]]
expect_failure 40001 "SELECT tw_signed_fixture.register_snapshot(3,$count2,'$head2','$snap2',decode('$snapshot2_hex','hex'))"
expect_failure 23514 "SELECT tw_signed_fixture.register_snapshot(2,$count2,'$head2','$snap2',decode('$snapshot1_hex','hex'))"
[[ "$(query "SELECT tw_signed_fixture.register_snapshot(2,$count2,'$head2','$snap2',decode('$snapshot2_hex','hex'))")" == 2 ]]
expect_failure 42501 "UPDATE tw_signed_fixture.snapshots SET snapshot_bytes=decode('00','hex') WHERE generation=1"
expect_failure 42501 "DELETE FROM tw_signed_fixture.snapshots WHERE generation=1"
run "INSERT INTO tw_signed_fixture.attempts(attempt_id,proposal_bytes,canonical_record,issued_at,expires_at) VALUES('$sid2',decode('$pp2','hex'),decode('$rr2','hex'),$issued2,$expires2),('$sid3',decode('$pp3','hex'),decode('$rr3','hex'),$issued3,$expires3)"
expect_failure P0001 "SELECT tw_signed_fixture.publish('$sid3','$pd3',$clock3,true)"
assert_true "SELECT count(*)=4 AND count(*) FILTER(WHERE kind='committed')=1 FROM tw_signed_fixture.inventory"
assert_true "SELECT revision=1 AND record_digest='$first_rd' FROM tw_signed_fixture.head"
# Existing race helper recognizes the checkpoint schema in its activity probe.
# Wrap the statements in a test-only named function with that prefix.
run "CREATE FUNCTION tw_checkpoint_fixture.publish_signed(p_id uuid,p_proposal text,p_now bigint) RETURNS bigint LANGUAGE sql SECURITY INVOKER SET search_path='' AS 'SELECT tw_signed_fixture.publish(p_id,p_proposal,p_now)'"
race signed-successor "SELECT tw_checkpoint_fixture.publish_signed('$sid2','$pd2',$clock2)" "SELECT tw_checkpoint_fixture.publish_signed('$sid3','$pd3',$clock3)" 40001
expect_failure 42501 "DELETE FROM tw_signed_fixture.attempts WHERE attempt_id='$sid3'"
expect_failure 23514 "UPDATE tw_signed_fixture.head SET revision=1,record_digest='$first_rd'"
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -m fast -w -t 10 stop >/dev/null
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -l "$work/server.log" -w -t 10 start -o "-c fsync=on -c synchronous_commit=on -c listen_addresses='' -k $socket -p $port" >/dev/null
first_actual="$(query "SELECT encode(a.canonical_record,'hex') FROM tw_signed_fixture.attempts a JOIN tw_signed_fixture.records r USING(attempt_id) WHERE r.revision=1")"
[[ "$first_actual" == "$first_record" ]]
[[ "$(query "SELECT tw_signed_fixture.lookup('$first_sid','$first_pd','$first_rd')")" == "$receipt" ]]
for candidate in 2 3; do
 if [[ "$candidate" == 2 ]]; then
  candidate_id="$sid2"; candidate_pp="$pp2"; candidate_rr="$rr2"; candidate_pd="$pd2"; candidate_rd="$rd2"; expected=committed-reference
 else
  candidate_id="$sid3"; candidate_pp="$pp3"; candidate_rr="$rr3"; candidate_pd="$pd3"; candidate_rd="$rd3"; expected=unknown
 fi
 actual="$(query "SELECT encode(proposal_bytes,'hex'),encode(canonical_record,'hex'),proposal_digest,record_digest FROM tw_signed_fixture.attempts WHERE attempt_id='$candidate_id'")"
 IFS='|' read -r actual_pp actual_rr actual_pd actual_rd <<<"$actual"
 [[ "$actual_pp|$actual_rr|$actual_pd|$actual_rd" == "$candidate_pp|$candidate_rr|$candidate_pd|$candidate_rd" ]]
 outcome="$(query "SELECT tw_signed_fixture.lookup('$candidate_id','$actual_pd','$actual_rd')")"
 [[ "$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts recover-next "$next_input" "$actual_pp" "$actual_rr" "$outcome" "$candidate_id" "$first_actual")" == "$expected" ]]
done
assert_true "SELECT (SELECT count(*) FROM tw_signed_fixture.snapshots)=2 AND (SELECT count(*) FROM tw_signed_fixture.records)=2 AND (SELECT count(*) FROM tw_signed_fixture.attempts)=3 AND (SELECT revision=2 AND record_digest='$rd2' FROM tw_signed_fixture.head)"
echo 'PASS signed successor continuity, competing attempt retention and two-revision recovery'
# Phase 40: expected events originate from the synthetic submission plan,
# not the database readback. Compare the entire inventory after restart.
expect_failure 42501 "UPDATE tw_signed_fixture.inventory SET kind='committed' WHERE ordinal=4"
expect_failure 42501 "DELETE FROM tw_signed_fixture.inventory WHERE ordinal=4"
expect_failure 42501 "TRUNCATE tw_signed_fixture.inventory"
expect_failure 23514 "INSERT INTO tw_signed_fixture.inventory(kind,attempt_id,proposal_digest,record_digest,revision) VALUES('committed','$sid3','$pd3','$rd3',2)"
cat >"$work/expected-inventory.json" <<EOF
[
 {"kind":"submitted","attemptId":"$first_sid","proposalDigest":"$first_pd","recordDigest":"$first_rd","revision":1},
 {"kind":"committed","attemptId":"$first_sid","proposalDigest":"$first_pd","recordDigest":"$first_rd","revision":1},
 {"kind":"submitted","attemptId":"$sid2","proposalDigest":"$pd2","recordDigest":"$rd2","revision":2},
 {"kind":"submitted","attemptId":"$sid3","proposalDigest":"$pd3","recordDigest":"$rd3","revision":2},
 {"kind":"committed","attemptId":"$sid2","proposalDigest":"$pd2","recordDigest":"$rd2","revision":2}
]
EOF
query "SELECT tw_signed_fixture.read_inventory()" >"$work/inventory.json"
[[ "$(node --experimental-strip-types scripts/disposable-publication-inventory.ts "$stream" "$work/expected-inventory.json" "$work/inventory.json")" == '5|2|1' ]]
echo 'PASS complete signed publication inventory, retained unresolved competitor and independent synthetic chain commitment'

# Phase 38B: independent reference database, same disposable cluster/owner.
# Pin genesis is initialized from the in-memory test-key vector, not read
# from the publication DB. It can remain behind that DB's publication head.
winner_actual="$(query "SELECT encode(proposal_bytes,'hex'),encode(canonical_record,'hex') FROM tw_signed_fixture.attempts WHERE attempt_id='$sid2'")"
IFS='|' read -r winner_pp winner_rr <<<"$winner_actual"
winner_evidence="$(query "SELECT tw_signed_fixture.lookup('$sid2','$pd2','$rd2')")"
loser_actual="$(query "SELECT encode(proposal_bytes,'hex'),encode(canonical_record,'hex') FROM tw_signed_fixture.attempts WHERE attempt_id='$sid3'")"
IFS='|' read -r loser_pp loser_rr <<<"$loser_actual"
loser_evidence="$(query "SELECT tw_signed_fixture.lookup('$sid3','$pd3','$rd3')")"
[[ "$winner_evidence" =~ ^[a-f0-9]{64}$ && "$loser_evidence" == unknown ]]
# Read persisted canonical materializations after restart, not the original input files.
stored1="$(query "SELECT encode(snapshot_bytes,'hex'),snapshot_digest FROM tw_signed_fixture.snapshots WHERE generation=1")"
stored2="$(query "SELECT encode(snapshot_bytes,'hex'),snapshot_digest FROM tw_signed_fixture.snapshots WHERE generation=2")"
IFS='|' read -r material1 digest1 <<<"$stored1"
IFS='|' read -r material2 digest2 <<<"$stored2"
[[ "$material1|$digest1" == "$snapshot1_hex|$snap" && "$material2|$digest2" == "$snapshot2_hex|$snap2" ]]
# Prove the advancement path cannot consult candidate fixture files.
rm -- "$work/signed-input.json" "$next_input"
psql_local -d postgres -c 'CREATE DATABASE tw_pin_fixture' >/dev/null
# Remaining calls operate on the independent database. No publication tables.
client() { psql_local -d tw_pin_fixture "$@"; }
client -f tests/sql/workflow-checkpoint-trust-pin-fixture.sql >/dev/null
inventory_genesis="$(node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts inventory-genesis "$stream")"
[[ "$inventory_genesis" =~ ^[a-f0-9]{64}$ ]]
run "BEGIN; INSERT INTO tw_pin_fixture.anchor VALUES(true,'$stream','$issuer','$key','$genesis','$witness_id','$witness_key'); INSERT INTO tw_pin_fixture.history(revision,digest,inventory_count,inventory_head) VALUES(0,'$genesis',0,'$inventory_genesis'); INSERT INTO tw_pin_fixture.head VALUES(true,0,'$genesis'); COMMIT;"
pin() { query "SELECT a.stream_id,a.issuer_id,a.public_key,h.revision,h.digest,i.inventory_count,i.inventory_head,a.witness_id,a.witness_key FROM tw_pin_fixture.anchor a CROSS JOIN tw_pin_fixture.head h JOIN tw_pin_fixture.history i ON i.revision=h.revision"; }
review_pin() {
 local proposal="$1" record="$2" evidence="$3" attempt="$4" generation="$5" trusted="$6"
 if [[ "$generation" == 1 ]]; then
  node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts advance-authenticated-pin "$trusted" "$attempt" 1 "$clock" "$proposal" "$record" "$evidence" "$material1" "$digest1" - - - "$work/signed-input.json.witness" "$work/inventory-first.json"
 else
  node --experimental-strip-types scripts/disposable-signed-checkpoint-publication.ts advance-authenticated-pin "$trusted" "$attempt" 2 "$clock2" "$proposal" "$record" "$evidence" "$material2" "$digest2" "$material1" "$digest1" "$first_actual" "$work/signed-input.json.witness" "$work/inventory.json"
 fi
}
pin_statement() {
 local er ed nr nd proposal ec eh nc nh wd wb
 IFS='|' read -r er ed nr nd proposal ec eh nc nh wd wb <<<"$1"
 [[ "$er" =~ ^[01]$ && "$nr" =~ ^[12]$ && "$ed" =~ ^[a-f0-9]{64}$ && "$nd" =~ ^[a-f0-9]{64}$ && "$proposal" =~ ^[a-f0-9]{64}$ && "$ec" =~ ^[0-9]+$ && "$nc" =~ ^[0-9]+$ && "$eh" =~ ^[a-f0-9]{64}$ && "$nh" =~ ^[a-f0-9]{64}$ && "$wd" =~ ^[a-f0-9]{64}$ && "$wb" =~ ^([a-f0-9]{2})+$ ]] || return 1
 printf "SELECT tw_pin_fixture.advance(%s,'%s',%s,'%s','%s',%s,'%s',%s,'%s','%s',decode('%s','hex'),%s)" "$er" "$ed" "$nr" "$nd" "$proposal" "$ec" "$eh" "$nc" "$nh" "$wd" "$wb" "$2"
}
pin0="$(pin)"
[[ "$pin0" == "$stream|$issuer|$key|0|$genesis|0|$inventory_genesis|$witness_pin" ]]
assert_true "SELECT to_regnamespace('tw_signed_fixture') IS NULL"
# Stage bounded immutable public evidence using COPY (not large SQL argv).
# A staged row is not a committed checkpoint. CAS binds its digest atomically.
node --experimental-strip-types scripts/disposable-full-publication-archive.ts pack 1 "$material1" "$digest1" "$work/inventory-first.json" "$first_sid" "$stored_proposal" "$stored_record" "$receipt" >"$work/archive-one.csv"
node --experimental-strip-types scripts/disposable-full-publication-archive.ts pack 2 "$material2" "$digest2" "$work/inventory.json" "$sid2" "$winner_pp" "$winner_rr" "$winner_evidence" "$sid3" "$loser_pp" "$loser_rr" "$loser_evidence" >"$work/archive-two.csv"
client -c "COPY tw_pin_fixture.publication_archive(revision,bytes) FROM STDIN WITH (FORMAT csv)" <"$work/archive-one.csv" >/dev/null
client -c "COPY tw_pin_fixture.publication_archive(revision,bytes) FROM STDIN WITH (FORMAT csv)" <"$work/archive-two.csv" >/dev/null
expect_failure 42501 "UPDATE tw_pin_fixture.publication_archive SET bytes=decode('00','hex') WHERE revision=1"
expect_failure 42501 "DELETE FROM tw_pin_fixture.publication_archive WHERE revision=2"
# Skipping the independently stored genesis pin is not allowed.
if review_pin "$winner_pp" "$winner_rr" "$winner_evidence" "$sid2" 2 "$pin0" >"$work/pin-skip.log" 2>&1; then echo 'Skipped pin accepted' >&2; exit 1; fi
step1="$(review_pin "$stored_proposal" "$stored_record" "$receipt" "$first_sid" 1 "$pin0")"
[[ "$step1" == "0|$genesis|1|$first_rd|$first_pd|0|$inventory_genesis|2|"* ]]
bytes_one="${step1##*|}"
step1_without_bytes="${step1%|*}"
witness_one="${step1_without_bytes##*|}"
step1_prefix="${step1_without_bytes%|*}"
inventory_one="${step1_prefix##*|}"
[[ "$witness_one" =~ ^[a-f0-9]{64}$ ]]
[[ "$inventory_one" =~ ^[a-f0-9]{64}$ ]]
expect_failure P0001 "$(pin_statement "$step1" true)"
[[ "$(pin)" == "$pin0" ]]
assert_true "SELECT count(*)=1 FROM tw_pin_fixture.history"
client -At -c "BEGIN; $(pin_statement "$step1" false); ROLLBACK;" >/dev/null
[[ "$(pin)" == "$pin0" ]]
run "$(pin_statement "$step1" false)"
pin1="$(pin)"
[[ "$pin1" == "$stream|$issuer|$key|1|$first_rd|2|$inventory_one|$witness_pin" ]]
# Capture an actually committed but older logical backup in the private cluster.
dump_pin() {
 env -i PATH="$PATH" LANG=C timeout --kill-after=5s 30s pg_dump -h "$socket" -p "$port" -U fixture --no-owner --no-acl --format=plain -d tw_pin_fixture >"$1"
}
dump_pin "$work/pin-revision-one.sql"
query "SELECT jsonb_agg(jsonb_build_object('revision',revision,'digest',digest,'previousDigest',previous_digest,'proposalDigest',proposal_digest,'inventoryCount',inventory_count,'inventoryHead',inventory_head,'witnessDigest',witness_digest,'witnessBytes',convert_from(witness_bytes,'UTF8')) ORDER BY revision) FROM tw_pin_fixture.history WHERE revision>0" >"$work/custody-first-witness.json"
query "SELECT jsonb_agg(jsonb_build_object('revision',a.revision,'digest',a.digest,'bytes',convert_from(a.bytes,'UTF8')) ORDER BY a.revision) FROM tw_pin_fixture.history h JOIN tw_pin_fixture.publication_archive a ON a.revision=h.revision AND a.digest=h.archive_digest" >"$work/custody-first-evidence.json"
seal_one="$(node --experimental-strip-types scripts/disposable-publication-restore.ts seal "$pin1" "$work/custody-first-witness.json" "$work/custody-first-evidence.json")"
[[ "$seal_one" =~ ^[a-f0-9]{64}$ ]]
expect_failure 40001 "$(pin_statement "$step1" false)"
if review_pin "$loser_pp" "$loser_rr" "$loser_evidence" "$sid3" 2 "$pin1" >"$work/pin-unknown.log" 2>&1; then echo 'Unknown publication accepted' >&2; exit 1; fi
step2="$(review_pin "$winner_pp" "$winner_rr" "$winner_evidence" "$sid2" 2 "$pin1")"
[[ "$step2" == "1|$first_rd|2|$rd2|$pd2|2|$inventory_one|5|"* ]]
bytes_two="${step2##*|}"
step2_without_bytes="${step2%|*}"
witness_two="${step2_without_bytes##*|}"
step2_prefix="${step2_without_bytes%|*}"
inventory_two="${step2_prefix##*|}"
[[ "$witness_two" =~ ^[a-f0-9]{64}$ && "$witness_two" != "$witness_one" ]]
[[ "$inventory_two" =~ ^[a-f0-9]{64}$ ]]
expect_failure 40001 "SELECT tw_pin_fixture.advance(1,'$first_rd',2,'$rd2','$pd2',2,repeat('0',64),5,'$inventory_two','$witness_two',decode('$bytes_two','hex'))"
expect_failure 22023 "SELECT tw_pin_fixture.advance(1,'$first_rd',2,'$rd2','$pd2',2,'$inventory_one',2,'$inventory_two','$witness_two',decode('$bytes_two','hex'))"
expect_failure 23514 "SELECT tw_pin_fixture.advance(1,'$first_rd',2,'$rd2','$pd2',2,'$inventory_one',5,'$inventory_two','$witness_two',decode('00','hex'))"
[[ "$(pin)" == "$pin1" ]]
# Both contenders use the same verified predecessor; only one CAS commits.
race pin-advance "$(pin_statement "$step2" false)" "$(pin_statement "$step2" false)" 40001 tw_pin_fixture
pin2="$(pin)"
[[ "$pin2" == "$stream|$issuer|$key|2|$rd2|5|$inventory_two|$witness_pin" ]]
expect_failure 23514 "UPDATE tw_pin_fixture.head SET revision=1,digest='$first_rd'"
expect_failure 42501 "UPDATE tw_pin_fixture.anchor SET genesis=repeat('f',64)"
expect_failure 42501 "DELETE FROM tw_pin_fixture.history WHERE revision=0"
expect_failure 23514 "INSERT INTO tw_pin_fixture.history(revision,digest,previous_digest,proposal_digest,inventory_count,inventory_head,witness_digest,witness_bytes) VALUES(3,repeat('f',64),'$rd2',repeat('e',64),7,repeat('a',64),encode(sha256(decode('00','hex')),'hex'),decode('00','hex'))"
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -m fast -w -t 10 stop >/dev/null
env -i PATH="$PATH" LANG=C pg_ctl -D "$data" -l "$work/server.log" -w -t 10 start -o "-c fsync=on -c synchronous_commit=on -c listen_addresses='' -k $socket -p $port" >/dev/null
[[ "$(pin)" == "$pin2" ]]
expect_failure 40001 "$(pin_statement "$step2" false)"
assert_true "SELECT count(*)=3 AND count(*) FILTER(WHERE revision=1 AND digest='$first_rd' AND previous_digest='$genesis' AND proposal_digest='$first_pd')=1 AND count(*) FILTER(WHERE revision=2 AND digest='$rd2' AND previous_digest='$first_rd' AND proposal_digest='$pd2')=1 FROM tw_pin_fixture.history"
echo 'PASS independent synthetic pin database, exact signed readback, atomic CAS and controlled restart'
echo 'PASS persisted canonical snapshot bytes, predecessor replay and pin advancement without candidate files'
assert_true "SELECT count(*)=3 AND count(*) FILTER(WHERE revision=0 AND inventory_count=0 AND inventory_head='$inventory_genesis')=1 AND count(*) FILTER(WHERE revision=1 AND inventory_count=2 AND inventory_head='$inventory_one')=1 AND count(*) FILTER(WHERE revision=2 AND inventory_count=5 AND inventory_head='$inventory_two')=1 FROM tw_pin_fixture.history"
echo 'PASS atomic inventory and checkpoint pin advancement, stale inventory rejection and restart'
assert_true "SELECT count(*) FILTER(WHERE revision=0 AND witness_digest IS NULL)=1 AND count(*) FILTER(WHERE revision=1 AND witness_digest='$witness_one')=1 AND count(*) FILTER(WHERE revision=2 AND witness_digest='$witness_two')=1 FROM tw_pin_fixture.history"
expect_failure 42501 "UPDATE tw_pin_fixture.anchor SET witness_key=public_key"
echo 'PASS independently pinned synthetic witness signatures and atomic witness reference retention after restart'
# Recover only from independently retained canonical public witness records.
rm -- "$work/signed-input.json.witness"
expect_failure 42501 "UPDATE tw_pin_fixture.history SET witness_bytes=decode('00','hex') WHERE revision=1"
query "SELECT jsonb_agg(jsonb_build_object('revision',revision,'digest',digest,'previousDigest',previous_digest,'proposalDigest',proposal_digest,'inventoryCount',inventory_count,'inventoryHead',inventory_head,'witnessDigest',witness_digest,'witnessBytes',convert_from(witness_bytes,'UTF8')) ORDER BY revision) FROM tw_pin_fixture.history WHERE revision>0" >"$work/witness-archive.json"
[[ "$(node --experimental-strip-types scripts/disposable-checkpoint-witness-archive.ts "$pin2" "$work/witness-archive.json")" == '2|5|not-established|disabled' ]]
echo 'PASS historical signed witness archive recovery without original witness bundle'
# Remove staging/readback inputs; recover only from committed independent history.
rm -- "$work/archive-one.csv" "$work/archive-two.csv" "$work/inventory-first.json" "$work/inventory.json" "$work/expected-inventory.json"
query "SELECT jsonb_agg(jsonb_build_object('revision',a.revision,'digest',a.digest,'bytes',convert_from(a.bytes,'UTF8')) ORDER BY a.revision) FROM tw_pin_fixture.history h JOIN tw_pin_fixture.publication_archive a ON a.revision=h.revision AND a.digest=h.archive_digest" >"$work/full-publication-archive.json"
[[ "$(node --experimental-strip-types scripts/disposable-full-publication-archive.ts recover "$pin2" "$work/witness-archive.json" "$work/full-publication-archive.json")" == '2|5|1|not-established|disabled' ]]
echo 'PASS full historical publication evidence replay from independent pin archive'
# Retain a verified expected seal outside both source and restored databases.
# This is a same-host fixture reference, not independently administered custody.
node --experimental-strip-types scripts/disposable-publication-restore.ts seal "$pin2" "$work/witness-archive.json" "$work/full-publication-archive.json" >"$work/retained-restore-seal"
[[ "$(cat "$work/retained-restore-seal")" =~ ^[a-f0-9]{64}$ ]]
# Issue a separate synthetic custody chain before reading any restored data.
seal_two="$(cat "$work/retained-restore-seal")"
env -i PATH="$PATH" LANG=C node --experimental-strip-types --permission \
 --allow-fs-read="$PWD/package.json" --allow-fs-read="$PWD/src" \
 --allow-fs-read="$PWD/scripts/disposable-recovery-custody-fixture.ts" \
 --allow-fs-read="$PWD/scripts/disposable-recovery-custody-worker.ts" \
 scripts/disposable-recovery-custody-worker.ts "$stream" "$seal_one" "$seal_two" >"$work/custody-bundle.json"
node --experimental-strip-types scripts/disposable-recovery-custody.ts split "$work/custody-bundle.json" "$work/retained-custody-pin.json" "$work/custody-records.json" "$work/custody-stale-records.json"
rm -- "$work/custody-bundle.json" "$work/custody-first-witness.json" "$work/custody-first-evidence.json"
dump_pin "$work/pin-revision-two.sql"
restore_pin() {
 local db="$1" dump="$2"
 [[ "$db" == tw_pin_restore_current || "$db" == tw_pin_restore_stale ]]
 psql_local -d postgres -c "CREATE DATABASE $db" >/dev/null
 psql_local -d "$db" -f "$dump" >"$work/restore-$db.log"
}
restore_pin tw_pin_restore_current "$work/pin-revision-two.sql"
restore_pin tw_pin_restore_stale "$work/pin-revision-one.sql"
# Every readback comes from the selected restored database, not the source.
restored_readback() {
 local db="$1"
 client() { psql_local -d "$restore_db" "$@"; }
 restore_db="$db"
 assert_true "SELECT to_regnamespace('tw_signed_fixture') IS NULL"
 pin >"$work/restored-pin.txt"
 query "SELECT jsonb_agg(jsonb_build_object('revision',revision,'digest',digest,'previousDigest',previous_digest,'proposalDigest',proposal_digest,'inventoryCount',inventory_count,'inventoryHead',inventory_head,'witnessDigest',witness_digest,'witnessBytes',convert_from(witness_bytes,'UTF8')) ORDER BY revision) FROM tw_pin_fixture.history WHERE revision>0" >"$work/restored-witness.json"
 query "SELECT jsonb_agg(jsonb_build_object('revision',a.revision,'digest',a.digest,'bytes',convert_from(a.bytes,'UTF8')) ORDER BY a.revision) FROM tw_pin_fixture.history h JOIN tw_pin_fixture.publication_archive a ON a.revision=h.revision AND a.digest=h.archive_digest" >"$work/restored-evidence.json"
}
restored_readback tw_pin_restore_current
[[ "$(cat "$work/restored-pin.txt")" == "$pin2" ]]
[[ "$(node --experimental-strip-types scripts/disposable-publication-restore.ts review "$(cat "$work/restored-pin.txt")" "$work/restored-witness.json" "$work/restored-evidence.json" "$work/retained-restore-seal")" == '2|5|1|not-established|disabled' ]]
expect_failure 42501 "DELETE FROM tw_pin_fixture.history WHERE revision=1"
echo 'PASS current logical restore against separately retained recovery seal'
review_custody() {
 node --experimental-strip-types scripts/disposable-recovery-custody.ts review "$(cat "$work/restored-pin.txt")" "$work/restored-witness.json" "$work/restored-evidence.json" "$work/retained-custody-pin.json" "$1"
}
[[ "$(review_custody "$work/custody-records.json")" == '2|5|1|not-established|disabled' ]]
if review_custody "$work/custody-stale-records.json" >"$work/custody-rollback.log" 2>&1; then echo 'Rolled-back custody chain accepted' >&2; exit 1; fi
grep -q 'RECOVERY_CUSTODY_INVALID' "$work/custody-rollback.log"
echo 'PASS authenticated custody restore and stale signed custody prefix rejection'
restored_readback tw_pin_restore_stale
[[ "$(cat "$work/restored-pin.txt")" == "$pin1" ]]
# The old backup is internally valid, even though its staged successor is not committed.
[[ "$(node --experimental-strip-types scripts/disposable-full-publication-archive.ts recover "$(cat "$work/restored-pin.txt")" "$work/restored-witness.json" "$work/restored-evidence.json")" == '1|2|0|not-established|disabled' ]]
if node --experimental-strip-types scripts/disposable-publication-restore.ts review "$(cat "$work/restored-pin.txt")" "$work/restored-witness.json" "$work/restored-evidence.json" "$work/retained-restore-seal" >"$work/stale-restore.log" 2>&1; then echo 'Stale restore accepted' >&2; exit 1; fi
grep -q 'PUBLICATION_RESTORE_INVALID' "$work/stale-restore.log"
echo 'PASS internally valid stale logical restore rejected against separately retained recovery seal'
if review_custody "$work/custody-records.json" >"$work/custody-stale-restore.log" 2>&1; then echo 'Custody accepted stale restore' >&2; exit 1; fi
grep -q 'RECOVERY_CUSTODY_INVALID' "$work/custody-stale-restore.log"
echo 'PASS independently pinned custody chain rejects stale restored database'

echo 'Synthetic references only; no signature authority, provider I/O or deployment.'
