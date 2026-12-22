#!/usr/bin/env bash
# Sourced by the local disposable runner. Never starts a cluster, installs a
# dependency or opens a connection. Report all detectable blockers together.
check_disposable_postgres_prerequisites() {
  local mode="${1:-}" cmd version uid failed=0
  local major=16
  local -a commands=(initdb pg_ctl psql)
  if [[ "$mode" == --pilot || "$mode" == --pilot-http ]]; then commands+=(pg_dump pg_restore); fi
  # Pilot migrations and archive tools may also run on a consistent PG17
  # installation. All other rehearsals retain the PostgreSQL 16 requirement.
  if [[ "$mode" == --pilot || "$mode" == --pilot-http ]]; then
    if version="$(env -i PATH="$PATH" LANG=C initdb --version 2>/dev/null)" &&
      [[ "$version" =~ ^initdb[[:space:]]+\(PostgreSQL\)[[:space:]]+17\.[0-9]+([[:space:]]|$) ]]; then
      major=17
    fi
  fi
  for cmd in "${commands[@]}"; do
    if ! command -v "$cmd" >/dev/null; then
      printf 'Missing local PostgreSQL tool: %s\n' "$cmd" >&2
      failed=1
    elif ! version="$(env -i PATH="$PATH" LANG=C "$cmd" --version 2>/dev/null)" ||
      [[ ! "$version" =~ ^${cmd}[[:space:]]+\(PostgreSQL\)[[:space:]]+${major}\.[0-9]+([[:space:]]|$) ]]; then
      printf 'Expected PostgreSQL %s for %s (check PATH).\n' "$major" "$cmd" >&2
      failed=1
    fi
  done
  if [[ "$mode" == --tls || "$mode" == --tls-node ]]; then
    if ! command -v openssl >/dev/null; then
      echo 'Missing openssl' >&2
      failed=1
    fi
  fi
  if [[ "$mode" == --tls-node || "$mode" == --pilot-http ]]; then
    if ! command -v node >/dev/null; then
      echo 'Missing Node.js (requires >=22.18.0).' >&2
      failed=1
    elif ! env -i PATH="$PATH" LANG=C node --input-type=commonjs -e 'const [major,minor]=process.versions.node.split(".").map(Number);process.exit(major>22||(major===22&&minor>=18)?0:1)' >/dev/null 2>&1; then
      echo "Node.js >=22.18.0 required for $mode." >&2
      failed=1
    elif ! env -i PATH="$PATH" LANG=C node --input-type=commonjs -e 'const r=require("node:module").createRequire(require("node:path").resolve("scripts/disposable-node-pg.ts"));process.exit(r("pg/package.json").version==="8.23.1"?0:1)' >/dev/null 2>&1; then
      echo 'Diagnostic pg@8.23.1 is missing or mismatched; install locked dependencies before running the Node checks.' >&2
      failed=1
    fi
  fi
  if ! uid="$(id -u)" || [[ ! "$uid" =~ ^[0-9]+$ ]]; then
    echo 'Unable to verify an unprivileged local account.' >&2
    failed=1
  elif [[ "$uid" == 0 ]]; then
    echo 'Run as an unprivileged local account, not root.' >&2
    failed=1
  fi
  if (( failed )); then return 2; fi
}
