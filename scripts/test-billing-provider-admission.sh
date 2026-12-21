#!/usr/bin/env bash
# Isolated F.4 SQL candidate review. Never connects to a configured database.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# -eq 0 ]] || { echo "Usage: bash scripts/test-billing-provider-admission.sh" >&2; exit 2; }
[[ "$(id -u)" != 0 ]] || { echo "Run as an unprivileged user" >&2; exit 2; }
bin="$(pg_config --bindir)"
for command in initdb pg_ctl createdb psql; do
  [[ -x "$bin/$command" ]] || { echo "Missing PostgreSQL executable: $command" >&2; exit 2; }
done
work="$(mktemp -d /tmp/talaworks-billing-provider.XXXXXXXX)"
chmod 700 "$work"
mkdir "$work/socket"
pg() { local command="$1"; shift; env -i PATH="$PATH" HOME="$work" LANG=C "$bin/$command" "$@"; }
cleanup() {
  if [[ -f "$work/data/postmaster.pid" ]] && ! pg pg_ctl -D "$work/data" -m immediate -w stop >/dev/null 2>&1; then
    echo "Disposable cluster could not be stopped; retained $work" >&2
    return 1
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
pg initdb -D "$work/data" -U fixture --auth-local=trust --auth-host=reject --no-locale --encoding=UTF8 >/dev/null
pg pg_ctl -D "$work/data" -l "$work/server.log" -o "-h '' -k '$work/socket' -p 55432 -c statement_timeout=20000" -w start
pg createdb -h "$work/socket" -p 55432 -U fixture talaworks_billing_provider_fixture
pg psql -X -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d talaworks_billing_provider_fixture -f tests/sql/billing-provider-admission-regression.sql

# Reuse observed-lock test orchestration against this same disposable DB.
admin() { pg psql -X -q -v ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -U fixture -d talaworks_billing_provider_fixture "$@"; }
source scripts/disposable-concurrency.sh
source scripts/disposable-billing-provider-concurrency.sh
run_billing_provider_concurrency
