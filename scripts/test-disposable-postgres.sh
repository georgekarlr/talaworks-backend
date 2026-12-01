#!/usr/bin/env bash
# Explicit local invocation only. Never connects to an existing DB.
set -euo pipefail
for cmd in initdb pg_ctl psql; do
  command -v "$cmd" >/dev/null || { echo "Missing local PostgreSQL tool: $cmd" >&2; exit 2; }
done
if [[ "$(id -u)" == 0 ]]; then
  echo "Run as an unprivileged local account, not root." >&2
  exit 2
fi
cd "$(dirname "$0")/.."
work="$(mktemp -d /tmp/talaworks-db.XXXXXXXX)"
chmod 700 "$work"
mkdir "$work/socket"
pg() { env -i PATH="$PATH" HOME="$work" LANG=C "$@"; }
cleanup() {
  if [[ -f "$work/data/postmaster.pid" ]] && ! pg pg_ctl -D "$work/data" -m immediate -w stop >/dev/null 2>&1; then
    echo "Unable to stop disposable cluster; retained $work for manual review." >&2
    return 1
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
pg initdb -D "$work/data" -U fixture --auth-local=trust --auth-host=reject --no-locale --encoding=UTF8
pg pg_ctl -D "$work/data" -l "$work/server.log" -o "-h '' -k '$work/socket' -p 55432" -w start
run() {
  printf '\n== %s ==\n' "$1"
  pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -f "$1"
}
run tests/sql/auth-fixture.sql
run docs/sql/c2-identity.sql
run docs/sql/c2-fk-indexes.sql
run docs/sql/c3-group-directory-candidate.sql
run tests/sql/group-directory-regression.sql
run docs/sql/c3-group-intake-candidate.sql
run tests/sql/group-intake-regression.sql
run docs/sql/d1-data-intake-candidate.sql
run tests/sql/data-intake-regression.sql
run docs/sql/d1-data-processing-candidate.sql
run tests/sql/data-processing-regression.sql
run docs/sql/d2-attachment-planning-candidate.sql
run tests/sql/attachment-plan-regression.sql
run docs/sql/d2-attachment-publication-candidate.sql
run tests/sql/attachment-publication-regression.sql
run docs/sql/d2-attachment-transfer-candidate.sql
run tests/sql/attachment-transfer-regression.sql
run docs/sql/d2-attachment-service-candidate.sql
run tests/sql/attachment-service-regression.sql
run docs/sql/d2-attachment-cleanup-candidate.sql
run tests/sql/attachment-cleanup-regression.sql
run docs/sql/d2-file-lifecycle-candidate.sql
run docs/sql/d2-cleanup-worker-candidate.sql
run docs/sql/d2-attachment-download-candidate.sql
run docs/sql/d2-runtime-preflight-candidate.sql
run tests/sql/attachment-final-boundary-regression.sql
run tests/sql/attachment-runtime-preflight-regression.sql
run docs/sql/d2-file-service-candidate.sql
run tests/sql/file-service-boundary-regression.sql
run docs/sql/d2-byos-binding-candidate.sql
run tests/sql/byos-binding-boundary-regression.sql
run docs/sql/d2-mixed-runtime-candidate.sql
run tests/sql/mixed-runtime-boundary-regression.sql
run docs/sql/d2-bound-byos-cleanup-candidate.sql
run tests/sql/bound-byos-cleanup-boundary-regression.sql
run docs/sql/d2-managed-binding-candidate.sql
run tests/sql/managed-binding-boundary-regression.sql
run docs/sql/d2-approval-output-foundation-candidate.sql
run tests/sql/approval-output-foundation-regression.sql
run docs/sql/d2-output-staging-candidate.sql
run tests/sql/output-staging-boundary-regression.sql
run docs/sql/d2-output-release-candidate.sql
run tests/sql/output-release-boundary-regression.sql
run docs/sql/d2-output-visibility-candidate.sql
run tests/sql/output-visibility-boundary-regression.sql
run docs/sql/d2-output-command-candidate.sql
run tests/sql/output-command-boundary-regression.sql
echo "Disposable SQL sequence completed; provider and concurrency verification remain separate."
