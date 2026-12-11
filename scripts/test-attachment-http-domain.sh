#!/usr/bin/env bash
# Disposable D2 domain integration, no external connections, no live credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
bin="$(pg_config --bindir)"
test -x "$bin/initdb"
[[ "$(id -u)" != 0 ]]
dir="$(mktemp -d)"
chmod 700 "$dir"
trap '"$bin/pg_ctl" -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
"$bin/initdb" -D "$dir/data" --auth-local=trust --auth-host=reject --no-locale --encoding=UTF8 >/dev/null
"$bin/pg_ctl" -D "$dir/data" -l "$dir/server.log" -o "-c listen_addresses= -c unix_socket_directories=$dir -c statement_timeout=20000" -w start
export PGHOST="$dir" PGPORT=5432 PGUSER="$(id -un)"
"$bin/createdb" talaworks_attachment_http_fixture
export PGDATABASE=talaworks_attachment_http_fixture
run() { printf '\n== %s ==\n' "$1"; "$bin/psql" -X -v ON_ERROR_STOP=1 -f "$1"; }
# Exact existing D2 migration order through multipart committed cleanup.
run tests/sql/auth-fixture.sql
run docs/sql/c2-identity.sql
run docs/sql/c2-fk-indexes.sql
run docs/sql/c3-group-directory-candidate.sql
run docs/sql/c3-group-intake-candidate.sql
run docs/sql/d1-data-intake-candidate.sql
run docs/sql/d1-data-processing-candidate.sql
run docs/sql/d2-attachment-planning-candidate.sql
run docs/sql/d2-attachment-publication-candidate.sql
run docs/sql/d2-attachment-transfer-candidate.sql
run docs/sql/d2-attachment-service-candidate.sql
run docs/sql/d2-attachment-cleanup-candidate.sql
run docs/sql/d2-cleanup-worker-candidate.sql
run docs/sql/d2-attachment-download-candidate.sql
run docs/sql/d2-file-lifecycle-candidate.sql
run docs/sql/d2-runtime-preflight-candidate.sql
run docs/sql/d2-file-service-candidate.sql
run docs/sql/d2-byos-binding-candidate.sql
run docs/sql/d2-mixed-runtime-candidate.sql
run docs/sql/d2-bound-byos-cleanup-candidate.sql
run docs/sql/d2-managed-binding-candidate.sql
run docs/sql/d2-approval-output-foundation-candidate.sql
run docs/sql/d2-output-staging-candidate.sql
run docs/sql/d2-output-release-candidate.sql
run docs/sql/d2-output-visibility-candidate.sql
run docs/sql/d2-output-command-candidate.sql
run docs/sql/d2-submitted-attachment-page-candidate.sql
run docs/sql/d2-submitted-attachment-page-api-candidate.sql
run docs/sql/d2-released-output-page-candidate.sql
run docs/sql/d2-released-output-page-service-candidate.sql
run docs/sql/d2-staff-output-readiness-candidate.sql
run docs/sql/d2-staff-output-page-candidate.sql
run docs/sql/d2-staff-output-page-service-candidate.sql
run docs/sql/d2-staff-output-transfer-service-candidate.sql
run docs/sql/d2-attachment-readiness-candidate.sql
run docs/sql/d2-draft-attachment-page-candidate.sql
run docs/sql/d2-multipart-ledger-candidate.sql
run docs/sql/d2-multipart-orchestration-candidate.sql
run docs/sql/d2-multipart-cleanup-candidate.sql
run docs/sql/d2-multipart-recovery-release-candidate.sql
run docs/sql/d2-multipart-commit-candidate.sql
run docs/sql/d2-multipart-receipt-lookup-candidate.sql
run docs/sql/d2-multipart-committed-cleanup-candidate.sql
run tests/sql/attachment-http-domain-auth-setup.sql
run docs/sql/attachment-http-claims-candidate.sql
run docs/sql/attachment-http-transfer-fixture-candidate.sql
run docs/sql/attachment-http-token-hook-fixture-candidate.sql
run docs/sql/attachment-http-multipart-fixture-candidate.sql
run docs/sql/attachment-http-lifecycle-fixture-candidate.sql
run docs/sql/attachment-http-staff-output-fixture-candidate.sql
run docs/sql/attachment-http-released-output-fixture-candidate.sql
run docs/sql/attachment-http-output-transfer-fixture-candidate.sql
run docs/sql/attachment-http-staff-multipart-fixture-candidate.sql
run docs/sql/attachment-http-cleanup-fixture-candidate.sql
run docs/sql/attachment-http-multipart-cleanup-fixture-candidate.sql
run docs/sql/attachment-http-purpose-owner-fixture-candidate.sql
run tests/sql/attachment-http-purpose-owner-regression.sql
run tests/sql/attachment-http-exact-privilege-matrix-regression.sql
run tests/sql/attachment-http-exact-data-privilege-regression.sql
run tests/sql/attachment-http-cleanup-regression.sql
run tests/sql/attachment-http-multipart-regression.sql
run tests/sql/attachment-http-staff-multipart-regression.sql
run tests/sql/attachment-http-multipart-cleanup-regression.sql
run tests/sql/attachment-http-real-domain-setup.sql
run tests/sql/attachment-http-token-hook-regression.sql
run tests/sql/attachment-http-lifecycle-regression.sql
run tests/sql/attachment-http-real-domain-regression.sql
