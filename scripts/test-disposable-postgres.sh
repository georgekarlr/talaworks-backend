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
  tests/sql/core-pilot-authorization-regression.sql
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
  docs/sql/d2-cleanup-worker-candidate.sql
  docs/sql/d2-attachment-download-candidate.sql
  docs/sql/d2-file-lifecycle-candidate.sql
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
  docs/sql/d2-submitted-attachment-page-candidate.sql
  tests/sql/submitted-attachment-page-boundary-regression.sql
  docs/sql/d2-submitted-attachment-page-api-candidate.sql
  tests/sql/submitted-attachment-page-regression.sql
  docs/sql/d2-released-output-page-candidate.sql
  docs/sql/d2-released-output-page-service-candidate.sql
  docs/sql/d2-staff-output-readiness-candidate.sql
  docs/sql/d2-staff-output-page-candidate.sql
  docs/sql/d2-staff-output-page-service-candidate.sql
  docs/sql/d2-staff-output-transfer-service-candidate.sql
  tests/sql/released-output-page-regression.sql
  docs/sql/d2-attachment-readiness-candidate.sql
  docs/sql/d2-draft-attachment-page-candidate.sql
  tests/sql/attachment-readiness-regression.sql
  docs/sql/d2-multipart-ledger-candidate.sql
  docs/sql/d2-multipart-orchestration-candidate.sql
  docs/sql/d2-multipart-cleanup-candidate.sql
  docs/sql/d2-multipart-recovery-release-candidate.sql
  docs/sql/d2-multipart-commit-candidate.sql
  docs/sql/d2-multipart-receipt-lookup-candidate.sql
  docs/sql/d2-multipart-committed-cleanup-candidate.sql
  tests/sql/multipart-ledger-regression.sql
  docs/sql/d3-workflow-foundation-candidate.sql
  tests/sql/workflow-foundation-regression.sql
  docs/sql/d3-workflow-publication-candidate.sql
  tests/sql/workflow-publication-regression.sql
  docs/sql/d3-workflow-lifecycle-candidate.sql
  tests/sql/workflow-lifecycle-regression.sql
  docs/sql/d3-workflow-transition-candidate.sql
  docs/sql/d3-workflow-guidance-candidate.sql
  docs/sql/d3-workflow-conversation-candidate.sql
  docs/sql/d3-workflow-step-access-candidate.sql
  docs/sql/d3-workflow-outcome-directions-candidate.sql
  docs/sql/d3-workflow-conditions-candidate.sql
  tests/sql/workflow-conditions-regression.sql
  docs/sql/d3-workflow-advanced-publication-candidate.sql
  tests/sql/workflow-advanced-publication-regression.sql
  docs/sql/d3-workflow-conditional-submission-candidate.sql
  tests/sql/workflow-conditional-submission-regression.sql
  docs/sql/d3-workflow-conditional-routes-candidate.sql
  tests/sql/workflow-conditional-routes-regression.sql
  docs/sql/d3-workflow-conditional-detail-candidate.sql
  tests/sql/workflow-conditional-detail-regression.sql
  docs/sql/d3-workflow-conditional-guide-candidate.sql
  tests/sql/workflow-conditional-guide-regression.sql
  tests/sql/workflow-transition-regression.sql
  tests/sql/workflow-guidance-regression.sql
  tests/sql/workflow-conversation-regression.sql
  tests/sql/workflow-step-access-regression.sql
  docs/sql/d3-workflow-attachment-ownership-candidate.sql
  tests/sql/workflow-attachment-ownership-regression.sql
  docs/sql/d3-workflow-attachment-reservation-candidate.sql
  tests/sql/workflow-attachment-reservation-regression.sql
  docs/sql/d3-workflow-verified-files-candidate.sql
  docs/sql/d3-workflow-upload-recovery-candidate.sql
  docs/sql/d3-workflow-final-decisions-candidate.sql
  docs/sql/d3-workflow-status-sharing-candidate.sql
  docs/sql/d3-workflow-retention-candidate.sql
  docs/sql/d3-workflow-frozen-cleanup-candidate.sql
  docs/sql/d3-workflow-cleanup-history-candidate.sql
  tests/sql/workflow-erasure-rehearsal.sql
  docs/sql/d3-workflow-conditional-admission-candidate.sql
  tests/sql/workflow-transfer-files-regression.sql
)
if [[ $# -gt 1 || ($# -eq 1 && "$1" != "--check-only" && "$1" != "--pilot" && "$1" != "--pilot-http" && "$1" != "--tls" && "$1" != "--tls-node") ]]; then
  echo "Usage: bash scripts/test-disposable-postgres.sh [--check-only|--pilot|--pilot-http|--tls|--tls-node]" >&2
  exit 2
fi
if [[ "${1:-}" == --pilot || "${1:-}" == --pilot-http ]]; then
  # Preserve the full D2 order before narrowing the bootstrap to the core pilot.
  pilot_migrations=()
  for file in "${sql_sequence[@]}"; do
    if [[ "$file" == docs/sql/d2-*-candidate.sql ]]; then pilot_migrations+=("$file"); fi
  done
  [[ ${#pilot_migrations[@]} == 36 &&
     ${pilot_migrations[0]} == docs/sql/d2-attachment-planning-candidate.sql &&
     ${pilot_migrations[-1]} == docs/sql/d2-multipart-committed-cleanup-candidate.sql ]] || {
    echo 'Review the pilot migration sequence before changing the recovery checkpoint.' >&2
    exit 1
  }
  # Only the pilot recovery clone stages these final NOLOGIN roles. The
  # general workflow and TLS fixtures manage their own role lifecycle.
  pilot_migrations+=(docs/sql/d2-multipart-restricted-runtime-candidate.sql
                     docs/sql/d2-restricted-login-staging-candidate.sql)
  check_sql_delimiters "${pilot_migrations[@]}" tests/sql/pilot-restored-identifiers.sql
  pilot_sequence=()
  for file in "${sql_sequence[@]}"; do
    pilot_sequence+=("$file")
    [[ "$file" != tests/sql/core-pilot-authorization-regression.sql ]] || break
  done
  [[ "${pilot_sequence[-1]}" == tests/sql/core-pilot-authorization-regression.sql ]]
  sql_sequence=("${pilot_sequence[@]}")
  check_sql_delimiters "${sql_sequence[@]}"
else
  check_sql_delimiters "${sql_sequence[@]}" tests/sql/restricted-tls-fixture.sql tests/sql/restricted-output-denials.sql tests/sql/multipart-fixture.sql tests/sql/workflow-attachment-race-fixture.sql tests/sql/workflow-object-identity-audit.sql tests/sql/workflow-admission-fixture.sql tests/sql/workflow-admission-assertions.sql tests/sql/workflow-admission-ordered.sql tests/sql/workflow-sharing-race-fixture.sql tests/sql/workflow-sharing-ordered.sql \
    tests/sql/workflow-erasure-race-fixture.sql
fi
if [[ "${1:-}" == "--check-only" ]]; then
  echo "Static delimiter check passed; SQL has NOT been executed."
  exit 0
fi
tls=false
if [[ "${1:-}" == "--tls" || "${1:-}" == "--tls-node" ]]; then tls=true; fi
source scripts/disposable-postgres-prerequisites.sh
check_disposable_postgres_prerequisites "${1:-}"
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
# The core authorization fixture requires listen_addresses to be empty.
# Keep the bootstrap and regression sequence socket-only in every mode.
pg pg_ctl -D "$work/data" -l "$work/server.log" -o "-h '' -k '$work/socket' -p 55432" -w start
run() {
  printf '\n== %s ==\n' "$1"
  pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -f "$1"
}
for file in "${sql_sequence[@]}"; do
  run "$file"
  if [[ "$file" == tests/sql/multipart-ledger-regression.sql ]]; then
    # Clone the clean migration checkpoint, so races cannot contaminate later fixtures.
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "CREATE DATABASE multipart_races TEMPLATE postgres"
    (
      admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d multipart_races "$@"; }
      source scripts/disposable-concurrency.sh
      source scripts/disposable-multipart-concurrency.sh
      run_disposable_multipart_concurrency
    )
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "DROP DATABASE multipart_races"
  fi
  if [[ "$file" == docs/sql/d3-workflow-conditional-admission-candidate.sql ]]; then
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "CREATE DATABASE workflow_admission_races TEMPLATE postgres"
    (
      admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d workflow_admission_races "$@"; }
      source scripts/disposable-concurrency.sh
      source scripts/disposable-workflow-admission-concurrency.sh
      run_disposable_workflow_admission_concurrency
    )
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "DROP DATABASE workflow_admission_races"
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "CREATE DATABASE workflow_frozen_races TEMPLATE postgres"
    (
      admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d workflow_frozen_races "$@"; }
      source scripts/disposable-concurrency.sh
      source scripts/disposable-workflow-admission-concurrency.sh
      run_disposable_workflow_frozen_concurrency
    )
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "DROP DATABASE workflow_frozen_races"
  fi
  if [[ "$file" == tests/sql/workflow-transfer-files-regression.sql ]]; then
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "CREATE DATABASE workflow_upload_races TEMPLATE postgres"
    (
      admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d workflow_upload_races "$@"; }
      source scripts/disposable-concurrency.sh
      source scripts/disposable-workflow-upload-concurrency.sh
      run_disposable_workflow_upload_concurrency
    )
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "DROP DATABASE workflow_upload_races"
  fi
  if [[ "$file" == tests/sql/workflow-attachment-reservation-regression.sql ]]; then
    # Keep committed synthetic race data and temporary gate changes separate
    # from later TLS fixtures and the canonical baseline database.
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "CREATE DATABASE workflow_attachment_races TEMPLATE postgres"
    (
      admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d workflow_attachment_races "$@"; }
      source scripts/disposable-concurrency.sh
      source scripts/disposable-workflow-attachment-concurrency.sh
      run_disposable_workflow_attachment_concurrency
    )
    pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "DROP DATABASE workflow_attachment_races"
  fi
done
if [[ "${1:-}" == --pilot || "${1:-}" == --pilot-http ]]; then
  echo "PASS disposable core pilot SQL authorization sequence (${#sql_sequence[@]} inputs); hosted verification remains separate."
  # Keep committed rows for overlapping staff sessions out of the quota fixtures.
  pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "CREATE DATABASE pilot_staff_races TEMPLATE postgres"
  (
    admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d pilot_staff_races "$@"; }
    admin -v staff_race=1 -f tests/sql/core-pilot-authorization-regression.sql
    source scripts/disposable-concurrency.sh
    source scripts/disposable-pilot-staff-concurrency.sh
    run_pilot_staff_concurrency
    source scripts/disposable-pilot-restore.sh
    run_pilot_restore "$1" "${pilot_migrations[@]}"
  )
  pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -c "DROP DATABASE pilot_staff_races"
  # Exercise exact selected later hosted function definitions on explicit
  # minimal fixture dependencies. Never apply full hosted migrations here.
  check_sql_delimiters tests/sql/hosted-pilot-function-subset-regression.sql tests/sql/hosted-pilot-quota-regression.sql tests/sql/hosted-pilot-quota-meter-assertion.sql tests/sql/hosted-pilot-quota-race-setup.sql tests/sql/hosted-pilot-enrollment-regression.sql tests/sql/hosted-pilot-storage-accounting-regression.sql tests/sql/hosted-pilot-multipart-regression.sql tests/sql/hosted-pilot-publication-regression.sql tests/sql/hosted-pilot-removal-regression.sql tests/sql/hosted-pilot-recovery-regression.sql tests/sql/hosted-pilot-staff-output-regression.sql tests/sql/hosted-pilot-output-release-regression.sql
  python3 scripts/extract-hosted-pilot-functions.py --fixture > "$work/reviewed-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --quota > "$work/quota-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --enrollment > "$work/enrollment-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --observation > "$work/observation-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --multipart > "$work/multipart-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --spend > "$work/spend-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --publication > "$work/publication-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --removal > "$work/removal-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --recovery > "$work/recovery-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --staff-output > "$work/staff-output-functions.sql"
  python3 scripts/extract-hosted-pilot-functions.py --output-release > "$work/output-release-functions.sql"
  python3 scripts/hosted-migration-preflight.py --fixture-check > "$work/migration-preflight-check.sql"
  python3 scripts/generate-removal-replay-correction.py --fixture-check > "$work/removal-correction-check.sql"
  python3 scripts/generate-identifier-correction.py --fixture-check > "$work/identifier-correction-check.sql"
  pg psql -X -v ON_ERROR_STOP=1 -v identifier_correction_check="$work/identifier-correction-check.sql" -v removal_correction_check="$work/removal-correction-check.sql" -v migration_preflight_check="$work/migration-preflight-check.sql" -v output_release_functions="$work/output-release-functions.sql" -v staff_output_functions="$work/staff-output-functions.sql" -v recovery_functions="$work/recovery-functions.sql" -v removal_functions="$work/removal-functions.sql" -v publication_functions="$work/publication-functions.sql" -v spend_functions="$work/spend-functions.sql" -v multipart_functions="$work/multipart-functions.sql" -v observation_functions="$work/observation-functions.sql" -v enrollment_functions="$work/enrollment-functions.sql" -v quota_functions="$work/quota-functions.sql" -v reviewed_functions="$work/reviewed-functions.sql" -h "$work/socket" -p 55432 -U fixture -d postgres -f tests/sql/hosted-pilot-function-subset-regression.sql
  echo "PASS selected hosted session, paid admission, quota, enrollment, storage accounting, multipart, publication, removal, recovery, staff-output and output-release regression; full hosted migration replay remains separate."
  pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres -f tests/sql/hosted-pilot-event-trigger-acl-regression.sql
  # The previous invocation rolled back. The following invocation prepares
  # committed synthetic rows only inside this newly initialized private
  # cluster so separate PostgreSQL sessions can observe contention.
  pg psql -X -v ON_ERROR_STOP=1 -v quota_race=1 -v quota_functions="$work/quota-functions.sql" -v reviewed_functions="$work/reviewed-functions.sql" -h "$work/socket" -p 55432 -U fixture -d postgres -f tests/sql/hosted-pilot-function-subset-regression.sql
  (
    admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres "$@"; }
    source scripts/disposable-concurrency.sh
    source scripts/disposable-pilot-quota-concurrency.sh
    run_pilot_quota_concurrency
  )
  exit 0
fi
echo "Disposable SQL sequence and configured reservation races completed; provider verification remains separate."

if $tls; then
  # All bootstrap sessions have exited. Restart the same cluster only for TLS checks.
  pg pg_ctl -D "$work/data" -m fast -w stop
  # Dedicated ephemeral certificate, local bind only, no external DB or secrets.
  pg openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
    -addext 'subjectAltName=DNS:localhost,IP:127.0.0.1' \
    -keyout "$work/data/server.key" -out "$work/data/server.crt" 2>/dev/null
  chmod 600 "$work/data/server.key"
  cp "$work/data/server.crt" "$work/root.crt"
  # Replace initdb's host reject rules; keep the private Unix socket admin path.
  cat > "$work/data/pg_hba.conf" <<'HBA'
local all fixture trust
hostssl postgres tw_attachment_api_login,tw_attachment_cleanup_login 127.0.0.1/32 scram-sha-256
hostnossl postgres tw_attachment_api_login,tw_attachment_cleanup_login 127.0.0.1/32 scram-sha-256
host all all 0.0.0.0/0 reject
host all all ::/0 reject
HBA
  pg pg_ctl -D "$work/data" -l "$work/server.log" -o "-h 127.0.0.1 -k '$work/socket' -p 55432 -c ssl=on" -w start
  run tests/sql/restricted-tls-fixture.sql
  # Ephemeral generated passwords are kept out of command arguments and CI logs.
  api_secret="$(pg openssl rand -hex 32)"
  cleanup_secret="$(pg openssl rand -hex 32)"
  admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d postgres "$@"; }
  printf "SET password_encryption='scram-sha-256'; ALTER ROLE tw_attachment_api_login PASSWORD '%s'; ALTER ROLE tw_attachment_cleanup_login PASSWORD '%s';\n" "$api_secret" "$cleanup_secret" | admin
  (umask 077; printf '127.0.0.1:55432:postgres:tw_attachment_api_login:%s\n127.0.0.1:55432:postgres:tw_attachment_cleanup_login:%s\n' "$api_secret" "$cleanup_secret" > "$work/pgpass")
  unset api_secret cleanup_secret
  client() {
    local login="$1" sslmode="$2"
    pg env PGPASSFILE="$work/pgpass" PGSSLMODE="$sslmode" PGSSLROOTCERT="$work/root.crt" PGCONNECT_TIMEOUT=5 \
      psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 55432 -U "$login" -d postgres
  }
  api() { client tw_attachment_api_login "$1"; }
  worker() { client tw_attachment_cleanup_login "$1"; }
  echo "== Restricted TLS API binding and privilege checks =="
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
do $$
declare m jsonb:=jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)));
begin
 if not tw_identity.attachment_bind_runtime(m) then raise exception 'Valid restricted TLS API manifest denied';end if;
 if not tw_identity.attachment_runtime_preflight(array['60000000-0000-4000-8000-000000000001'::uuid]) then raise exception 'Bound manifest preflight denied';end if;
 if tw_identity.attachment_bind_runtime(m||m) then raise exception 'Duplicate destination accepted';end if;
 if coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb <> '[]'::jsonb then raise exception 'Failed bind retained manifest';end if;
 if tw_identity.attachment_bind_runtime(jsonb_set(m,'{0,fingerprint}',to_jsonb(repeat('b',64)))) then raise exception 'Wrong physical binding accepted';end if;
 if not tw_identity.attachment_bind_runtime(m) then raise exception 'Rebinding failed';end if;
 begin perform 1 from tw_identity.attachment_destinations;raise exception 'Direct private table read accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.bound_storage_cleanup_target('90000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001',repeat('a',64),'talaworks_managed');raise exception 'API cleanup call accepted';exception when insufficient_privilege then null;end;
end $$;
commit;
do $$begin
 if coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb <> '[]'::jsonb then raise exception 'Manifest leaked after commit';end if;
end $$;
SQL
  api disable <<'SQL'
begin;
set local role tw_attachment_service;
do $$begin
 if tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Plaintext API accepted';end if;
end $$;
rollback;
SQL
  echo "== Fail closed on expanded API permissions =="
  # Deliberate fixture-only privilege escalation; revoke before normal tests.
  admin <<'SQL'
grant select on tw_identity.attachment_destinations to tw_attachment_service;
SQL
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
do $$begin
 if tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Overprivileged API accepted';end if;
end $$;
rollback;
SQL
  admin <<'SQL'
revoke select on tw_identity.attachment_destinations from tw_attachment_service;
grant authenticated to tw_attachment_api_login;
SQL
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
do $$begin
 if tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Extra API role membership accepted';end if;
end $$;
rollback;
SQL
  admin <<'SQL'
revoke authenticated from tw_attachment_api_login;
SQL
  echo "== Restricted TLS cleanup worker checks =="
  worker disable <<'SQL'
begin;
set local role tw_attachment_cleanup;
do $$begin
 begin perform tw_identity.bound_storage_cleanup_target('90000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001',repeat('a',64),'talaworks_managed');raise exception 'Plaintext worker accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  admin <<'SQL'
grant select on tw_identity.attachment_reservations to tw_attachment_cleanup;
SQL
  worker verify-full <<'SQL'
begin;
set local role tw_attachment_cleanup;
do $$begin
 begin perform tw_identity.bound_storage_cleanup_target('90000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001',repeat('a',64),'talaworks_managed');raise exception 'Overprivileged worker accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  admin <<'SQL'
revoke select on tw_identity.attachment_reservations from tw_attachment_cleanup;
SQL
  worker verify-full <<'SQL'
begin;
set local role tw_attachment_cleanup;
do $$
declare r uuid:='90000000-0000-4000-8000-000000000001';d uuid:='60000000-0000-4000-8000-000000000001';t jsonb;
begin
 t:=tw_identity.bound_storage_cleanup_target(r,d,repeat('a',64),'talaworks_managed');
 if t->>'generation' is distinct from 'fixture-generation' or t->>'reservationId' is distinct from r::text then raise exception 'Wrong worker target';end if;
 begin perform tw_identity.bound_storage_cleanup_target(r,d,repeat('b',64),'talaworks_managed');raise exception 'Wrong worker binding accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.finish_bound_storage_cleanup(r,(t->>'cleanupKey')::uuid,(t->>'objectId')::uuid,'wrong-generation',d,repeat('a',64),'talaworks_managed');raise exception 'Wrong cleanup evidence accepted';exception when insufficient_privilege then null;end;
 begin perform 1 from tw_identity.attachment_reservations;raise exception 'Worker private table read accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.attachment_bind_runtime('[]');raise exception 'Worker API bind accepted';exception when insufficient_privilege then null;end;
 -- Synthetic verified absence only: no provider interaction.
 perform tw_identity.finish_bound_storage_cleanup(r,(t->>'cleanupKey')::uuid,(t->>'objectId')::uuid,t->>'generation',d,repeat('a',64),'talaworks_managed');
end $$;
commit;
SQL
  admin <<'SQL'
do $$begin
 if not exists(select 1 from tw_identity.attachment_reservations where id='90000000-0000-4000-8000-000000000001' and released_at is not null and release_reason='verified_absent') then raise exception 'Worker completion missing';end if;
 if tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>0 then raise exception 'Verified absence did not release capacity';end if;
end $$;
SQL
  echo "Restricted TLS API and cleanup worker fixture completed; provider absence was synthetic."
  # Reuse only this cluster and private admin socket for concurrent fixture checks.
  source scripts/disposable-concurrency.sh
  run_disposable_concurrency
  echo "== Actual restricted TLS output privilege denials =="
  # Read only synthetic IDs from the already completed concurrency fixture.
  output_ids="$(admin -Atc "select id,object_id,attempt_id,attachment_id from tw_identity.approval_output_reservations where draft_id='a0000000-0000-4000-8000-000000000001' and released_at is null")"
  IFS='|' read -r out_res out_obj out_attempt out_att <<< "$output_ids"
  for identifier in "$out_res" "$out_obj" "$out_attempt" "$out_att"; do
    [[ "$identifier" =~ ^[0-9a-f-]{36}$ ]]
  done
  output_denials() {
    local role="$1"
    printf '%s\n' 'begin;' "set local role $role;" \
      "set local tw.test_output_reservation='$out_res';" \
      "set local tw.test_output_object='$out_obj';" \
      "set local tw.test_output_attempt='$out_attempt';" \
      "set local tw.test_output_attachment='$out_att';"
    if [[ "$role" == tw_attachment_service ]]; then
      cat <<'SQL'
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
do $$begin
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Expected restricted API manifest binding failed';end if;
end $$;
SQL
    fi
    cat tests/sql/restricted-output-denials.sql
    printf '%s\n' 'rollback;'
  }
  output_denials tw_attachment_service | api verify-full
  output_denials tw_attachment_cleanup | worker verify-full
  echo "== Restricted TLS released output read wrappers =="
  # Scope checks use the committed synthetic release from concurrency, not real storage.
  admin <<'SQL'
update tw_identity.data_intake_gate set attachment_downloads_enabled=true,approval_output_downloads_enabled=true where singleton;
SQL
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}';
do $$begin
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Expected manifest binding failed';end if;
 begin perform tw_identity.service_released_output_page('80000000-0000-4000-8000-000000000002',null,100);raise exception 'Default-off released page accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  admin <<'SQL'
update tw_identity.data_intake_gate set released_output_pages_enabled=true where singleton;
SQL
  {
    printf '%s\n' 'begin;' 'set local role tw_attachment_service;' "set local tw.test_output_attachment='$out_att';"
    cat <<'SQL'
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}';
do $$
declare s uuid:='80000000-0000-4000-8000-000000000002';a uuid:=current_setting('tw.test_output_attachment')::uuid;p jsonb;t jsonb;
begin
 begin perform tw_identity.service_released_output_page(s,null,100);raise exception 'Unbound page accepted';exception when insufficient_privilege then null;end;
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Expected manifest binding failed';end if;
 p:=tw_identity.service_released_output_page(s,null,100);
 if jsonb_array_length(p->'items')<>1 or p->'items'->0->>'attachmentId' is distinct from a::text or p->>'nextCursor' is not null then raise exception 'Released page fixture mismatch';end if;
 t:=tw_identity.service_released_output_target(s,a);
 if t->>'attachmentId' is distinct from a::text or t->>'generation' is distinct from 'fixture-race-generation' then raise exception 'Wrong released target';end if;
 begin perform tw_identity.service_released_output_target(s,'90000000-0000-4000-8000-000000000001');raise exception 'Wrong attachment accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 if jsonb_array_length(tw_identity.service_released_output_page(s,null,100)->'items')<>1 then raise exception 'Scoped manager denied';end if;
 perform set_config('request.jwt.claims','{}',true);
 begin perform tw_identity.service_released_output_page(s,null,100);raise exception 'Missing actor accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  } | api verify-full
  worker verify-full <<'SQL'
begin;
set local role tw_attachment_cleanup;
do $$begin
 begin perform tw_identity.service_released_output_page('80000000-0000-4000-8000-000000000002',null,100);raise exception 'Worker released page accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  admin <<'SQL'
update tw_identity.data_intake_gate set released_output_pages_enabled=false,attachment_downloads_enabled=false,approval_output_downloads_enabled=false where singleton;
SQL
  echo "Restricted TLS released page and target wrapper tests passed."
  echo "== Restricted TLS bounded staff management wrappers =="
  admin <<'SQL'
insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id)
values ('80000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',1,gen_random_uuid(),'submitted',now(),gen_random_uuid());
insert into tw_identity.data_case_workflow(submission_id,state) values ('80000000-0000-4000-8000-000000000003','in_review');
SQL
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
do $$begin
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Expected manifest binding failed';end if;
 begin perform tw_identity.service_staff_output_page('80000000-0000-4000-8000-000000000003',1,null,true,null,100);raise exception 'Default-off staff page accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  admin <<'SQL'
update tw_identity.data_intake_gate set staff_output_pages_enabled=true where singleton;
SQL
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
do $$
declare s uuid:='80000000-0000-4000-8000-000000000003';p jsonb;d uuid;receipt jsonb;cmd jsonb;
begin
 begin perform tw_identity.service_staff_output_page(s,1,null,true,null,100);raise exception 'Unbound staff page accepted';exception when insufficient_privilege then null;end;
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Expected manifest binding failed';end if;
 p:=tw_identity.service_staff_output_page(s,1,null,true,null,100);
 if p->'summary'->>'draftId' is not null or not (p->'allowedCommands' ? 'create') then raise exception 'Missing create action';end if;
 receipt:=tw_identity.service_staff_output_command(s,1,'{"kind":"create","caseRevision":1}');
 d:=(receipt->>'draftId')::uuid;
 if d is null or receipt->>'revision' is distinct from '1' or receipt ? 'items' or receipt ? 'slots' then raise exception 'Unbounded or invalid create receipt';end if;
 p:=tw_identity.service_staff_output_page(s,1,null,true,null,100);
 if p->'summary'->>'draftId' is distinct from d::text or not (p->'allowedCommands' ? 'take_over') then raise exception 'Draft discovery failed';end if;
 cmd:=jsonb_build_object('kind','take_over','draftId',d,'caseRevision',1,'revision',1,'confirm',true);
 begin perform tw_identity.service_staff_output_command(s,2,cmd);raise exception 'Wrong case accepted';exception when invalid_parameter_value then null;end;
 begin perform tw_identity.service_staff_output_command(s,1,cmd||'{"extra":true}');raise exception 'Unknown command field accepted';exception when invalid_parameter_value then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}',true);
 receipt:=tw_identity.service_staff_output_command(s,1,cmd);
 if receipt->>'revision' is distinct from '2' or receipt->>'kind' is distinct from 'take_over' then raise exception 'Takeover receipt mismatch';end if;
 begin perform tw_identity.service_staff_output_page(s,1,1,false,null,100);raise exception 'Stale staff revision accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.service_staff_output_command(s,1,cmd);raise exception 'Stale command accepted';exception when serialization_failure then null;end;
 begin perform tw_identity.service_staff_output_command(s,1,jsonb_build_object('kind','approve_release','draftId',d,'caseRevision',1,'revision',2,'reason','Reviewed','confirm',true));raise exception 'Missing required outputs accepted';exception when serialization_failure then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}',true);
 begin perform tw_identity.service_staff_output_page(s,1,null,true,null,100);raise exception 'Applicant staff page accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.service_staff_output_command(s,1,'{"kind":"create","caseRevision":1}');raise exception 'Applicant command accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  # Fixture-only synthetic committed generation and unclaimed reservation.
  # Roll back service mutations, then remove the synthetic seed before quota checks.
  admin <<'SQL'
begin;
update tw_identity.attachment_destinations set quota_bytes=10485760 where id='60000000-0000-4000-8000-000000000001';
insert into tw_identity.approval_output_drafts(id,submission_id,author_id,case_revision)
values ('a0000000-0000-4000-8000-000000000003','80000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001',1);
insert into tw_identity.approval_output_reservations(id,draft_id,destination_id,slot_id,request_key,expected_bytes,expected_mime,expected_sha256,expires_at)
values ('c0000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000002',gen_random_uuid(),10,'application/pdf',repeat('a',64),now()+interval '5 minutes');
insert into tw_identity.approval_output_reservations(id,draft_id,destination_id,slot_id,request_key,expected_bytes,expected_mime,expected_sha256,expires_at,attempt_id,claim_revision,generation,committed_at,attachment_id)
values ('c0000000-0000-4000-8000-000000000002','a0000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000002',gen_random_uuid(),10,'application/pdf',repeat('b',64),now()+interval '5 minutes',gen_random_uuid(),1,'fixture-staff-generation',now(),gen_random_uuid());
commit;
SQL
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
do $$
declare s uuid:='80000000-0000-4000-8000-000000000003';d uuid:='a0000000-0000-4000-8000-000000000003';p jsonb;receipt jsonb;
begin
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Expected manifest binding failed';end if;
 p:=tw_identity.service_staff_output_page(s,1,1,false,null,100);
 if p->'summary'->>'blockingCount' is distinct from '1' or p->'allowedCommands' ? 'approve_release' then raise exception 'Blocker ignored';end if;
 receipt:=tw_identity.service_staff_output_command(s,1,jsonb_build_object('kind','remove','draftId',d,'reservationId','c0000000-0000-4000-8000-000000000001','revision',1,'confirm',true));
 if receipt->>'revision' is distinct from '2' or receipt->>'released' is distinct from 'false' or receipt ? 'items' then raise exception 'Removal receipt mismatch';end if;
 p:=tw_identity.service_staff_output_page(s,1,2,false,null,100);
 if p->'summary'->>'activeCount' is distinct from '1' or not (p->'allowedCommands' ? 'approve_release') then raise exception 'Readiness did not reflect removal';end if;
 receipt:=tw_identity.service_staff_output_command(s,1,jsonb_build_object('kind','approve_release','draftId',d,'caseRevision',1,'revision',2,'reason','Fixture reviewed','confirm',true));
 if receipt->>'caseRevision' is distinct from '2' or receipt->>'revision' is distinct from '2' or receipt->>'released' is distinct from 'true' or receipt ? 'items' then raise exception 'Release receipt mismatch';end if;
 p:=tw_identity.service_staff_output_page(s,2,2,false,null,100);
 if p->'summary'->>'released' is distinct from 'true' or jsonb_array_length(p->'allowedCommands')<>0 or p->'items'->0->>'canRemove' is distinct from 'false' then raise exception 'Released draft remained editable';end if;
end $$;
rollback;
SQL
  worker verify-full <<'SQL'
begin;
set local role tw_attachment_cleanup;
do $$begin
 begin perform tw_identity.service_staff_output_page('80000000-0000-4000-8000-000000000003',1,null,true,null,100);raise exception 'Worker staff page accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.service_staff_output_command('80000000-0000-4000-8000-000000000003',1,'{"kind":"create","caseRevision":1}');raise exception 'Worker command accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  echo "== Restricted TLS staff transfer and independent cleanup wrappers =="
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
do $$
declare s uuid:='80000000-0000-4000-8000-000000000003';d uuid:='a0000000-0000-4000-8000-000000000003';slot uuid:='70000000-0000-4000-8000-000000000002';
begin
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Manifest rejected';end if;
 begin perform tw_identity.service_reserve_output_attachment(s,d,1,slot,gen_random_uuid(),10,'application/pdf',repeat('c',64));raise exception 'Default-off transfer accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  admin <<'SQL'
update tw_identity.data_intake_gate set staff_output_transfers_enabled=true,staff_output_cleanup_worker_enabled=true where singleton;
SQL
  api verify-full <<'SQL'
begin;
set local role tw_attachment_service;
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
do $$
declare s uuid:='80000000-0000-4000-8000-000000000003';d uuid:='a0000000-0000-4000-8000-000000000003';slot uuid:='70000000-0000-4000-8000-000000000002';r uuid;attempt uuid;obj uuid;reserved jsonb;claim jsonb;receipt jsonb;k uuid:=gen_random_uuid();
begin
 begin perform tw_identity.service_reserve_output_attachment(s,d,1,slot,k,10,'application/pdf',repeat('c',64));raise exception 'Unbound transfer accepted';exception when insufficient_privilege then null;end;
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Manifest rejected';end if;
 perform tw_identity.service_staff_output_command(s,1,jsonb_build_object('kind','remove','draftId',d,'reservationId','c0000000-0000-4000-8000-000000000001','revision',1,'confirm',true));
 begin perform tw_identity.service_reserve_output_attachment(gen_random_uuid(),d,2,slot,k,10,'application/pdf',repeat('c',64));raise exception 'Wrong submission accepted';exception when insufficient_privilege then null;end;
 reserved:=tw_identity.service_reserve_output_attachment(s,d,2,slot,k,10,'application/pdf',repeat('c',64));
 r:=(reserved->>'reservationId')::uuid;
 if r is null or reserved->>'submissionId' is distinct from s::text or reserved->>'draftId' is distinct from d::text or reserved ? 'objectId' then raise exception 'Reservation projection mismatch';end if;
 if reserved is distinct from tw_identity.service_reserve_output_attachment(s,d,2,slot,k,10,'application/pdf',repeat('c',64)) then raise exception 'Reservation replay mismatch';end if;
 claim:=tw_identity.service_claim_output_attachment(s,d,r,2);
 attempt:=(claim->>'attemptId')::uuid;obj:=(claim->>'objectId')::uuid;
 if attempt is null or obj is null or claim->>'submissionId' is distinct from s::text then raise exception 'Claim scope mismatch';end if;
 begin perform tw_identity.service_claim_output_attachment(s,d,r,2);raise exception 'Duplicate claim accepted';exception when serialization_failure then null;end;
 -- Marker has no actor or manifest, but only an existing exact claim is writable.
 perform set_config('request.jwt.claims','{}',true);
 perform set_config('tw.runtime_destinations','[]',true);
 begin perform tw_identity.service_record_output_stored(s,d,r,gen_random_uuid(),obj,'fixture-output-upload');raise exception 'Wrong attempt accepted';exception when insufficient_privilege then null;end;
 perform tw_identity.service_record_output_stored(s,d,r,attempt,obj,'fixture-output-upload');
 perform tw_identity.service_record_output_stored(s,d,r,attempt,obj,'fixture-output-upload');
 begin perform tw_identity.service_record_output_stored(s,d,r,attempt,obj,'another-generation');raise exception 'Generation changed';exception when serialization_failure then null;end;
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
 if not tw_identity.attachment_bind_runtime(jsonb_build_array(jsonb_build_object('destinationId','60000000-0000-4000-8000-000000000001','mode','talaworks_managed','fingerprint',repeat('a',64)))) then raise exception 'Manifest rejected';end if;
 begin perform tw_identity.service_commit_verified_output(s,d,r,attempt,2,obj,'fixture-output-upload',11,repeat('c',64),'application/pdf');raise exception 'Wrong bytes accepted';exception when insufficient_privilege then null;end;
 receipt:=tw_identity.service_commit_verified_output(s,d,r,attempt,2,obj,'fixture-output-upload',10,repeat('c',64),'application/pdf');
 if receipt->>'revision' is distinct from '3' or receipt->>'draftId' is distinct from d::text or receipt ? 'generation' then raise exception 'Receipt mismatch';end if;
 begin perform tw_identity.service_bound_output_cleanup_target(r,'60000000-0000-4000-8000-000000000001',repeat('a',64),'talaworks_managed');raise exception 'API cleanup target accepted';exception when insufficient_privilege then null;end;
end $$;
rollback;
SQL
  # Fixture-only known generation; do not call any provider.
  admin <<'SQL'
update tw_identity.approval_output_reservations set cleanup_key='d0000000-0000-4000-8000-000000000003',cleanup_requested_at=clock_timestamp()
where id='c0000000-0000-4000-8000-000000000002';
update tw_identity.data_intake_gate set staff_output_pages_enabled=false,staff_output_transfers_enabled=false where singleton;
SQL
  worker verify-full <<'SQL'
begin;
set local role tw_attachment_cleanup;
do $$
declare r uuid:='c0000000-0000-4000-8000-000000000002';dst uuid:='60000000-0000-4000-8000-000000000001';t jsonb;
begin
 begin perform tw_identity.service_claim_output_attachment('80000000-0000-4000-8000-000000000003','a0000000-0000-4000-8000-000000000003',r,1);raise exception 'Worker upload accepted';exception when insufficient_privilege then null;end;
 begin perform tw_identity.service_bound_output_cleanup_target(r,dst,repeat('b',64),'talaworks_managed');raise exception 'Wrong binding accepted';exception when insufficient_privilege then null;end;
 t:=tw_identity.service_bound_output_cleanup_target(r,dst,repeat('a',64),'talaworks_managed');
 if t->>'generation' is distinct from 'fixture-staff-generation' or t->>'cleanupKey' is distinct from 'd0000000-0000-4000-8000-000000000003' then raise exception 'Cleanup target mismatch';end if;
 begin perform tw_identity.service_finish_bound_output_cleanup(r,(t->>'cleanupKey')::uuid,(t->>'objectId')::uuid,'wrong',dst,repeat('a',64),'talaworks_managed');raise exception 'Wrong generation accepted';exception when insufficient_privilege then null;end;
 perform tw_identity.service_finish_bound_output_cleanup(r,(t->>'cleanupKey')::uuid,(t->>'objectId')::uuid,t->>'generation',dst,repeat('a',64),'talaworks_managed');
 perform tw_identity.service_finish_bound_output_cleanup(r,(t->>'cleanupKey')::uuid,(t->>'objectId')::uuid,t->>'generation',dst,repeat('a',64),'talaworks_managed');
end $$;
rollback;
SQL
  admin <<'SQL'
update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false where singleton;
SQL
  echo "Restricted staff transfer and cleanup wrapper checks completed (synthetic provider evidence)."
  admin <<'SQL'
begin;
delete from tw_identity.approval_output_reservations where draft_id='a0000000-0000-4000-8000-000000000003';
delete from tw_identity.approval_output_drafts where id='a0000000-0000-4000-8000-000000000003';
update tw_identity.attachment_destinations set quota_bytes=1025 where id='60000000-0000-4000-8000-000000000001';
commit;
SQL
  admin <<'SQL'
update tw_identity.data_intake_gate set staff_output_pages_enabled=false where singleton;
SQL
  echo "Restricted TLS bounded staff management wrapper tests passed."
  admin <<'SQL'
do $$begin
 if tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>1025
 or (select count(*) from tw_identity.approval_output_releases where submission_id='80000000-0000-4000-8000-000000000002')<>1
 then raise exception 'Restricted output denial changed charge or release';end if;
end $$;
SQL
  echo "Restricted output denials passed: both TLS service roles, 30 existing private functions, 4 private relations, 10 direct operation denials per role; underlying functions remain ungranted."
  if [[ "${1:-}" == "--tls-node" ]]; then
    pg openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=untrusted \
      -keyout "$work/untrusted.key" -out "$work/untrusted.crt" 2>/dev/null
    pg node --experimental-strip-types --dns-result-order=ipv4first scripts/disposable-node-pg.ts "$work" api
    reservation="$(admin -Atc "select id from tw_identity.attachment_reservations where request_key='92000000-0000-4000-8000-000000000002'")"
    [[ "$reservation" =~ ^[0-9a-f-]{36}$ ]]
    admin <<SQL
begin;
set local role authenticated;
set local request.jwt.claims='{"sub":"00000000-0000-4000-8000-000000000002","session_id":"10000000-0000-4000-8000-000000000002"}';
select public.tw_d2_request_attachment_removal('80000000-0000-4000-8000-000000000001','$reservation',3,true);
commit;
SQL
    pg node --experimental-strip-types --dns-result-order=ipv4first scripts/disposable-node-pg.ts "$work" cleanup "$reservation"
    admin <<'SQL'
do $$begin
 if tw_identity.destination_charged_bytes('60000000-0000-4000-8000-000000000001')<>601
 or (select revision from tw_identity.data_submissions where id='80000000-0000-4000-8000-000000000001')<>5
 or not exists(select 1 from tw_identity.attachment_reservations where request_key='92000000-0000-4000-8000-000000000002' and released_at is not null and release_reason='verified_absent')
 then raise exception 'Node adapter cleanup accounting mismatch';end if;
end $$;
SQL
    echo "Node pg adapter integration completed; provider evidence was synthetic."
  fi
  rm -f "$work/pgpass"
fi
