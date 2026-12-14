#!/usr/bin/env bash
# Local synthetic persistence verification only; no live connection parameters.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'This runner accepts no connection arguments.' >&2; exit 64; }
source scripts/disposable-postgres-prerequisites.sh
runners=(
  scripts/test-disposable-writer-fencing.sh
  scripts/test-disposable-dual-journal.sh
  scripts/test-disposable-credential-lifecycle.sh
  scripts/test-disposable-admission-attempt.sh
  scripts/test-disposable-dispatch-handoff.sh
  scripts/test-disposable-global-checkpoint.sh
)
check_disposable_postgres_prerequisites
for runner in "${runners[@]}"; do
  bash -n "$runner"
done
failed=0
for runner in "${runners[@]}"; do
  printf '\n=== %s ===\n' "$runner"
  if env -i PATH="$PATH" LANG=C bash "$runner"; then
    printf 'PASS %s\n' "$runner"
  else
    status=$?
    printf 'FAIL %s (exit %s)\n' "$runner" "$status" >&2
    failed=$((failed+1))
  fi
done
printf '\n%d/%d persistence runners passed\n' "$((${#runners[@]}-failed))" "${#runners[@]}"
(( failed == 0 ))
