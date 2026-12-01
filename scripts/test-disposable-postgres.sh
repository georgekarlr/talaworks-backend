#!/usr/bin/env bash
# Explicit local invocation only. Never connects to an existing DB.
set -euo pipefail
cd "$(dirname "$0")/.."
# A narrow static check, not a SQL parser. Detect the known accidental
# single-dollar block delimiters before any database is started.
check_sql_delimiters() {
  local file
  for file in "$@"; do
    if [[ ! -r "$file" ]]; then
      printf 'Missing SQL input: %s\n' "$file" >&2
      return 1
    fi
    awk '
      {
        line = tolower($0)
        if (line ~ /(^|[[:space:]])(do|as|end)[[:space:]]+\$([[:space:];]|$)/ ||
            line ~ /(^|[[:space:]])do[[:space:]]+\$begin([[:space:];]|$)/) {
          printf "%s:%d: possible single-dollar block delimiter\n", FILENAME, FNR > "/dev/stderr"
          bad = 1
        }
        line = $0
        pairs += gsub(/\$\$/, "", line)
      }
      END {
        if (pairs % 2) {
          printf "%s: odd number of untagged dollar delimiters\n", FILENAME > "/dev/stderr"
          bad = 1
        }
        exit bad ? 1 : 0
      }
    ' "$file" || return 1
  done
}
sql_sequence=(
  tests/sql/auth-fixture.sql
  docs/sql/c2-identity.sql
  docs/sql/c2-fk-indexes.sql
  docs/sql/c3-group-directory-candidate.sql
  tests/sql/group-directory-regression.sql
  docs/sql/c3-group-intake-candidate.sql
  tests/sql/group-intake-regression.sql
  docs/sql/d1-data-intake-candidate.sql
  tests/sql/data-intake-regression.sql
  docs/sql/d1-data-processing-candidate.sql
  tests/sql/data-processing-regression.sql
  docs/sql/d2-attachment-planning-candidate.sql
  tests/sql/attachment-plan-regression.sql
  docs/sql/d2-attachment-publication-candidate.sql
  tests/sql/attachment-publication-regression.sql
  docs/sql/d2-attachment-transfer-candidate.sql
  tests/sql/attachment-transfer-regression.sql
  docs/sql/d2-attachment-service-candidate.sql
  tests/sql/attachment-service-regression.sql
  docs/sql/d2-attachment-cleanup-candidate.sql
  tests/sql/attachment-cleanup-regression.sql
  docs/sql/d2-file-lifecycle-candidate.sql
  docs/sql/d2-cleanup-worker-candidate.sql
  docs/sql/d2-attachment-download-candidate.sql
  docs/sql/d2-runtime-preflight-candidate.sql
  tests/sql/attachment-final-boundary-regression.sql
  tests/sql/attachment-runtime-preflight-regression.sql
  docs/sql/d2-file-service-candidate.sql
  tests/sql/file-service-boundary-regression.sql
  docs/sql/d2-byos-binding-candidate.sql
  tests/sql/byos-binding-boundary-regression.sql
  docs/sql/d2-mixed-runtime-candidate.sql
  tests/sql/mixed-runtime-boundary-regression.sql
  docs/sql/d2-bound-byos-cleanup-candidate.sql
  tests/sql/bound-byos-cleanup-boundary-regression.sql
  docs/sql/d2-managed-binding-candidate.sql
  tests/sql/managed-binding-boundary-regression.sql
  docs/sql/d2-approval-output-foundation-candidate.sql
  tests/sql/approval-output-foundation-regression.sql
  docs/sql/d2-output-staging-candidate.sql
  tests/sql/output-staging-boundary-regression.sql
  docs/sql/d2-output-release-candidate.sql
  tests/sql/output-release-boundary-regression.sql
  docs/sql/d2-output-visibility-candidate.sql
  tests/sql/output-visibility-boundary-regression.sql
  docs/sql/d2-output-command-candidate.sql
  tests/sql/output-command-boundary-regression.sql
)
if [[ $# -gt 1 || ($# -eq 1 && "$1" != "--check-only") ]]; then
  echo "Usage: bash scripts/test-disposable-postgres.sh [--check-only]" >&2
  exit 2
fi
check_sql_delimiters "${sql_sequence[@]}"
if [[ $# -eq 1 ]]; then
  echo "Static delimiter check passed; SQL has NOT been executed."
  exit 0
fi
for cmd in initdb pg_ctl psql; do
  command -v "$cmd" >/dev/null || { echo "Missing local PostgreSQL tool: $cmd" >&2; exit 2; }
done
if [[ "$(id -u)" == 0 ]]; then
  echo "Run as an unprivileged local account, not root." >&2
  exit 2
fi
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
for file in "${sql_sequence[@]}"; do
  run "$file"
done
echo "Disposable SQL sequence completed; provider and concurrency verification remain separate."
