#!/usr/bin/env bash
# Shell-only orchestration fixture: fake admin, no PostgreSQL or network.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
source scripts/disposable-concurrency.sh

admin() {
  if [[ "$1" == -Atc ]]; then
    case "$2" in
      *"state='idle in transaction'"*) [[ -f "$work/ready" ]] && echo 1 || echo 0 ;;
      *"pg_blocking_pids"*) [[ -f "$work/waiting" && ! -f "$work/committed" ]] && echo 1 || echo 0 ;;
      *) return 1 ;;
    esac
    return
  fi
  local lane="" line
  while IFS= read -r line; do
    case "$line" in
      "set local application_name='tw-race-first';") lane=first ;;
      "set local application_name='tw-race-second';") lane=second ;;
      'first fixture;') [[ "$lane" == first ]] || return 1 ;;
      'prepared second fixture;')
        [[ "$lane" == second && -f "$work/prepared" && -f "$work/ready" ]] || return 1
        touch "$work/waiting"
        for ((j=0;j<100;j++)); do
          [[ -f "$work/committed" ]] && break
          sleep 0.02
        done
        [[ -f "$work/committed" ]] || return 1
        ;;
      '\echo TW_RACE_READY')
        if [[ "$lane" == first ]]; then touch "$work/ready"; fi
        echo TW_RACE_READY ;;
      'commit;')
        if [[ "$lane" == first ]]; then
          [[ -f "$work/releasing" ]] || return 1
          touch "$work/committed"
        fi ;;
      '\q') return 0 ;;
    esac
  done
}
prepare_fixture() {
  [[ -f "$work/ready" && ! -f "$work/waiting" && ! -f "$work/committed" ]]
  touch "$work/prepared"
  second='prepared second fixture;'
}
release_fixture() {
  [[ -f "$work/prepared" && -f "$work/waiting" && ! -f "$work/committed" ]]
  touch "$work/releasing"
}
disposable_race shell-hook 'first fixture;' '' success '' release_fixture prepare_fixture
[[ -f "$work/committed" ]]
echo 'Disposable race hook ordering verified with synthetic shell fixture.'
