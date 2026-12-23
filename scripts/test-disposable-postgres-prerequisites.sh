#!/usr/bin/env bash
# Local shell regression with synthetic version probes. No database or network.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/disposable-postgres-prerequisites.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
bin="$work/bin"
mkdir "$bin"
ln -s "$(command -v env)" "$bin/env"
real_path="$PATH"
write_mock() {
  printf '#!/bin/sh\n%s\n' "$2" > "$bin/$1"
  chmod +x "$bin/$1"
}
reset_mocks() {
  local cmd major="${1:-16}"
  for cmd in initdb pg_ctl psql pg_dump pg_restore; do
    write_mock "$cmd" "[ \"\$1\" = --version ] || exit 90; printf '%s\\n' '$cmd (PostgreSQL) $major.4 (Debian fixture)'"
  done
  write_mock id "[ \"\$1\" = -u ] || exit 90; echo 1000"
  write_mock openssl 'exit 90'
  write_mock node 'case "$*" in *process.versions.node*|*pg/package.json*) exit 0;; *) exit 90;; esac'
}
count=0
expect() {
  local label="$1" mode="$2" wanted="$3" needle="${4:-}" result status=0
  result="$(PATH="$bin" check_disposable_postgres_prerequisites "$mode" 2>&1)" || status=$?
  if [[ "$status" != "$wanted" || ( -n "$needle" && "$result" != *"$needle"* ) ]]; then
    printf 'FAIL %s: status=%s, output=%s\n' "$label" "$status" "$result" >&2
    exit 1
  fi
  ((count+=1))
  printf 'PASS %s\n' "$label"
}
reset_mocks 17
expect 'pilot PostgreSQL 17 archive tools' --pilot 0
expect 'pilot HTTP PostgreSQL 17 archive tools' --pilot-http 0
expect 'non-pilot SQL still requires 16' '' 2 'Expected PostgreSQL 16 for initdb'
write_mock pg_dump "echo 'pg_dump (PostgreSQL) 16.16'"
expect 'pilot rejects mixed archive versions' --pilot 2 'Expected PostgreSQL 17 for pg_dump'
reset_mocks
expect 'pilot archive tools' --pilot 0
expect 'pilot HTTP uses locked client' --pilot-http 0
rm "$bin/openssl"
expect 'pilot HTTP needs no TLS tools' --pilot-http 0
rm "$bin/node"
expect 'pilot HTTP requires Node' --pilot-http 2 'Missing Node.js'
expect 'plain pilot skips Node' --pilot 0
reset_mocks
rm "$bin/pg_dump" "$bin/pg_restore"
expect 'pilot requires backup' --pilot 2 'Missing local PostgreSQL tool: pg_dump'
expect 'pilot requires restore' --pilot 2 'Missing local PostgreSQL tool: pg_restore'
expect 'pilot HTTP requires restore' --pilot-http 2 'Missing local PostgreSQL tool: pg_restore'
expect 'ordinary SQL skips archive tools' '' 0
reset_mocks
write_mock pg_restore "echo 'pg_restore (PostgreSQL) 15.13'"
expect 'pilot rejects mismatched restore' --pilot 2 'Expected PostgreSQL 16 for pg_restore'
reset_mocks
expect 'supported TLS + Node' --tls-node 0
rm "$bin/node" "$bin/openssl"
expect 'SQL-only skips TLS and Node' '' 0
expect 'TLS requires openssl' --tls 2 'Missing openssl'
reset_mocks
rm "$bin/node"
expect 'TLS-only skips Node' --tls 0
expect 'TLS + Node requires Node' --tls-node 2 'Missing Node.js'
reset_mocks
rm "$bin/initdb" "$bin/psql"
expect 'missing tool detection' --tls-node 2 'Missing local PostgreSQL tool: initdb'
expect 'aggregates missing tools' --tls-node 2 'Missing local PostgreSQL tool: psql'
reset_mocks
write_mock pg_ctl "echo 'pg_ctl (PostgreSQL) 15.13'"
expect 'mismatched PG major' --tls-node 2 'Expected PostgreSQL 16 for pg_ctl'
reset_mocks
write_mock psql "echo 'psql (PostgreSQL) 160.4'"
expect 'reject malformed major' --tls-node 2 'Expected PostgreSQL 16 for psql'
reset_mocks
write_mock initdb 'exit 1'
expect 'failed version probe' '' 2 'Expected PostgreSQL 16 for initdb'
reset_mocks
write_mock node 'case "$*" in *process.versions.node*) exit 1;; *) exit 90;; esac'
expect 'unsupported Node' --tls-node 2 'Node.js >=22.18.0 required'
reset_mocks
write_mock node 'case "$*" in *process.versions.node*) exit 0;; *pg/package.json*) exit 1;; *) exit 90;; esac'
expect 'missing or mismatched diagnostic pg' --tls-node 2 'Diagnostic pg@8.23.1'
reset_mocks
write_mock id 'echo 0'
expect 'reject root' --tls-node 2 'Run as an unprivileged local account'
reset_mocks
write_mock id 'exit 1'
expect 'reject unknown uid' --tls-node 2 'Unable to verify an unprivileged local account'
PATH="$real_path"
printf '%s prerequisite checks passed (synthetic tools only).\n' "$count"
