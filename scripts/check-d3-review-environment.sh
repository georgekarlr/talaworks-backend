#!/usr/bin/env bash
# Read-only local prerequisite report. Never installs, starts, connects,
# migrates, dispatches CI, reads secrets or changes deployment settings.
set -euo pipefail
if [[ $# != 2 || ! "$2" =~ ^[0-9a-f]{40}$ ]]; then
  echo 'Usage: bash scripts/check-d3-review-environment.sh BACKEND_CHECKOUT EXACT_COMMIT' >&2
  exit 64
fi
root="$1"; expected="$2"; failed=0
pass() { printf 'PASS %s\n' "$1"; }
block() { printf 'BLOCK %s\n' "$1"; failed=1; }
local_run() { env -i PATH="$PATH" LANG=C "$@"; }
if [[ -d "$root" ]] && command -v git >/dev/null && actual="$(local_run git -C "$root" rev-parse --verify HEAD 2>/dev/null)" && [[ "$actual" == "$expected" ]]; then
  pass 'Pinned backend commit'
  if status="$(local_run git -C "$root" status --porcelain --untracked-files=normal 2>/dev/null)" && [[ -z "$status" ]]; then pass 'Clean checkout'; else block 'Checkout is not clean or status unavailable'; fi
else
  block 'Exact backend checkout unavailable or commit mismatch'
fi
if command -v node >/dev/null && local_run node --input-type=commonjs -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||a===22&&b>=18?0:1)' >/dev/null 2>&1; then
  pass 'Node >=22.18.0'
else block 'Node >=22.18.0 required'; fi
if command -v npm >/dev/null; then pass 'npm available'; else block 'npm missing'; fi
if [[ -r "$root/package-lock.json" && -d "$root/node_modules" ]]; then
  pass 'Backend lockfile and dependency directory present (not an integrity check)'
else block 'Backend locked dependencies not prepared'; fi
for cmd in initdb pg_ctl psql; do
  if command -v "$cmd" >/dev/null && v="$(local_run "$cmd" --version 2>/dev/null)" && [[ "$v" =~ ^${cmd}[[:space:]]+\(PostgreSQL\)[[:space:]]+16\.[0-9]+([[:space:]]|$) ]]; then
    pass "PostgreSQL 16 $cmd"
  else block "PostgreSQL 16 $cmd missing or mismatched"; fi
done
if [[ "$(id -u)" != 0 ]]; then pass 'Unprivileged account'; else block 'Use an unprivileged test account'; fi
if command -v unshare >/dev/null && local_run unshare --net true >/dev/null 2>&1; then
  pass 'Network namespace creation available (isolation still must be configured)'
else block 'Network namespace unavailable to this account; use a reviewed isolated runner'; fi
if (( failed )); then
  echo 'NOT READY: prerequisites incomplete; no tests or installation attempted.'
  exit 2
fi
echo 'PREREQUISITES PRESENT: not a test pass, isolation proof, or activation approval.'
