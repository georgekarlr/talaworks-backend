#!/usr/bin/env bash
# Sourced by the pilot runner after the staff races. No external connection settings.
# All databases live inside one throwaway cluster with the same synthetic roles.
pilot_snapshot() {
  local db="$1" dest="$2"
  # Remove per-export psql restriction keys. Some server builds regenerate
  # pg_attver on restore. Normalize only that number on standalone column
  # options, preserving the column, ACLs, function definitions and every row.
  pg pg_dump "${pilot_connection[@]}" -d "$db" --format=plain |
    sed -E -e '/^\\(un)?restrict [A-Za-z0-9]+$/d' \
      -e 's/^(ALTER TABLE ONLY (auth|tw_identity)\.[a-z_]+ ALTER COLUMN [a-z_]+ SET \(pg_attver=)[0-9]+\);$/\1<generated>);/' > "$dest"
  [[ -s "$dest" ]]
}

pilot_query() {
  local db="$1"
  shift
  pg psql -X -q -v ON_ERROR_STOP=1 "${pilot_connection[@]}" -d "$db" "$@"
}

# The same actors, receipt and revision must work on both sides of recovery.
pilot_check_access() {
  local db="$1"
  # Exercise the RPCs under real database roles. Reopening and closing
  # the case are transaction-local so the recovered checkpoint remains frozen.
  pilot_query "$db" -v receipt="$receipt" <<SQL
BEGIN;
UPDATE tw_identity.data_intake_gate SET enabled=true,processing_enabled=true WHERE singleton;
SET LOCAL ROLE anon;
DO \$\$
BEGIN
 BEGIN PERFORM public.tw_c2_session(); RAISE EXCEPTION 'Anonymous session accepted after restore'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END \$\$;
RESET ROLE;
SET LOCAL pilot.receipt = :'receipt';
$(pilot_staff_session 2)
DO \$\$
BEGIN
 IF public.tw_d1_my_submission('$draft')->>'receiptId' IS DISTINCT FROM current_setting('pilot.receipt')
    OR public.tw_d1_my_history('$draft')->'workflow'->>'decision' IS DISTINCT FROM 'approved'
 THEN RAISE EXCEPTION 'Applicant lost receipt or decision after restore'; END IF;
 BEGIN PERFORM 1 FROM tw_identity.data_submissions; RAISE EXCEPTION 'Private table exposed after restore'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END \$\$;
$(pilot_staff_session 3)
DO \$\$
BEGIN
 BEGIN PERFORM public.tw_d1_my_history('$draft'); RAISE EXCEPTION 'Outsider read restored history'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.tw_d1_staff_detail('$org','$grp','$draft'); RAISE EXCEPTION 'Outsider read restored case'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END \$\$;
$(pilot_staff_session 4)
DO \$\$
BEGIN
 IF public.tw_d1_received('$org')->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Revoked inbox access returned'; END IF;
 BEGIN PERFORM public.tw_d1_staff_command('$org','$grp','$draft',$rev,'close','Denied'); RAISE EXCEPTION 'Revoked staff closed restored case'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END \$\$;
$(pilot_staff_session 1)
DO \$\$
BEGIN
 IF public.tw_d1_staff_command('$org','$grp','$draft',$rev,'close','Recovery check')->'workflow'->>'state' IS DISTINCT FROM 'closed'
 THEN RAISE EXCEPTION 'Owner cannot close restored case'; END IF;
END \$\$;
ROLLBACK;
SQL
}

pilot_check_roles() {
  [[ "$(admin -Atc "
    SELECT count(*) FROM pg_roles
    WHERE rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login',
                      'tw_attachment_service','tw_attachment_cleanup')
      AND NOT (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole
               OR rolreplication OR rolbypassrls)
  ")" == 4 ]] || { echo 'Unexpected attachment role state' >&2; return 1; }
}

pilot_check_gates() {
  local db="$1" expected="$2"
  # Check every column, including newly added flags. Null is not a closed gate.
  [[ "$(pilot_query "$db" -Atc "
    SELECT count(*) FROM tw_identity.data_intake_gate g
    WHERE singleton AND (SELECT count(*) FROM jsonb_each(to_jsonb(g)-'singleton'))=$expected
      AND NOT EXISTS (SELECT FROM jsonb_each(to_jsonb(g)-'singleton') WHERE value <> 'false'::jsonb)
  ")" == 1 ]] || { echo "Unexpected gate state in $db" >&2; return 1; }
}

# Force a failure after the gate column and first destination table are created.
# The candidate itself must own the transaction that undoes those writes.
pilot_check_interrupted_migration() {
  local candidate="$1"
  admin -c 'CREATE TABLE tw_identity.group_attachment_plans (fixture boolean)'
  if admin -f "$candidate" >"$dir/interrupted.log" 2>&1; then
    echo 'Planning accepted a conflicting table' >&2
    return 1
  fi
  grep -Fq 'relation "group_attachment_plans" already exists' "$dir/interrupted.log"
  admin -c 'DROP TABLE tw_identity.group_attachment_plans'
  pilot_snapshot "$source_db" "$dir/interrupted.sql"
  cmp "$dir/before.sql" "$dir/interrupted.sql"
  echo 'PASS interrupted planning migration rolled back to the closed checkpoint'
}

pilot_restore_archive() {
  local db="$1" archive="$2"
  pg pg_restore "${pilot_connection[@]}" -d "$db" --single-transaction --exit-on-error "$archive"
}

# Deliberately collide with a later schema. Even the earlier auth schema must
# disappear on failure, and the pre-existing target must remain unchanged.
pilot_check_interrupted_restore() {
  local db=pilot_restore_conflict
  admin -c 'CREATE DATABASE pilot_restore_conflict TEMPLATE template0'
  pilot_query "$db" -c 'CREATE SCHEMA tw_identity'
  pilot_snapshot "$db" "$dir/conflict-before.sql"
  if pilot_restore_archive "$db" "$dir/pilot.dump" >"$dir/conflict.log" 2>&1; then
    echo 'Restore accepted a conflicting schema' >&2
    return 1
  fi
  grep -Fq 'schema "tw_identity" already exists' "$dir/conflict.log"
  pilot_snapshot "$db" "$dir/conflict-after.sql"
  cmp "$dir/conflict-before.sql" "$dir/conflict-after.sql"
  admin -c 'DROP DATABASE pilot_restore_conflict'
  echo 'PASS failed archive restore left the conflicting target unchanged'
}

# The HTTP test changes permissions and revokes a session. Only its disposable
# clone reopens intake, leaving the archive comparison databases frozen.
pilot_http_check() {
  local db="$1"
  [[ "$mode" == --pilot-http ]] || return 0
  case "$db" in
    pilot_staff_races|pilot_restored) ;;
    *) return 1 ;;
  esac
  admin -c "CREATE DATABASE pilot_http TEMPLATE $db"
  pilot_query pilot_http -c 'UPDATE tw_identity.data_intake_gate SET enabled=true,processing_enabled=true WHERE singleton'
  pg node --experimental-strip-types scripts/disposable-pilot-http.mjs "$work"
  admin -c 'DROP DATABASE pilot_http'
}

pilot_verify_archive() {
  local archive="$1" expected="$2" gates="$3" target_db=pilot_restored
  admin -c 'CREATE DATABASE pilot_restored TEMPLATE template0'
  pilot_restore_archive "$target_db" "$archive"
  pilot_snapshot "$target_db" "$dir/after.sql"
  if [[ "$gates" == 23 ]]; then
    python3 scripts/compare-pilot-upgrade.py "$expected" "$dir/after.sql"
    pilot_query "$target_db" -f tests/sql/pilot-restored-identifiers.sql
  else
    cmp "$expected" "$dir/after.sql"
  fi
  pilot_check_gates "$target_db" "$gates"
  pilot_check_access "$target_db"
  pilot_http_check "$target_db"
  pilot_snapshot "$target_db" "$dir/verified.sql"
  cmp "$dir/after.sql" "$dir/verified.sql"
  admin -c 'DROP DATABASE pilot_restored'
  echo "PASS archive recovery with $gates gates closed, permissions and approved receipt preserved"
}

run_pilot_restore() (
  set -euo pipefail
  local -a pilot_connection=(-h "$work/socket" -p 55432 -U fixture -w)
  local mode="$1"
  shift
  local dir="$work/restore" candidate="$1" file
  local source_db=pilot_staff_races
  local draft org grp rev receipt id

  [[ "$(admin -Atc "SELECT current_user||':'||current_database()||':'||current_setting('listen_addresses')")" == 'fixture:pilot_staff_races:' ]]
  [[ "$(admin -Atc 'SHOW data_directory')" == "$work/data" ]]
  mkdir -m 700 "$dir"
  pilot_http_check "$source_db"
  # Prove the candidate refuses an open gate before closing it for backup.
  if admin -f "$candidate" >"$dir/open-gate.log" 2>&1; then
    echo 'Attachment migration accepted an open pilot' >&2
    exit 1
  fi
  grep -Fq 'ERROR:  D1 gates must remain disabled' "$dir/open-gate.log"
  admin -c 'UPDATE tw_identity.data_intake_gate SET enabled=false, processing_enabled=false WHERE singleton'
  [[ "$(admin -Atc "SELECT count(*) FROM tw_identity.data_submissions WHERE status='submitted'")" == 1 ]]
  IFS='|' read -r draft org grp rev receipt < <(admin -Atc "SELECT id,org_id,group_id,revision,receipt_id FROM tw_identity.data_submissions WHERE status='submitted'")
  for id in "$draft" "$org" "$grp"; do [[ "$id" =~ ^[0-9a-f-]{36}$ ]]; done
  [[ "$rev" =~ ^[1-9][0-9]*$ && -n "$receipt" ]]
  pilot_snapshot "$source_db" "$dir/before.sql"
  pg pg_dump "${pilot_connection[@]}" -d "$source_db" -Fc -f "$dir/pilot.dump"
  pilot_check_gates "$source_db" 2
  pilot_check_interrupted_migration "$candidate"
  for file in "$@"; do
    printf 'Applying %s\n' "$file"
    admin -f "$file"
  done
  pilot_check_gates "$source_db" 23
  [[ "$(admin -Atc "SELECT to_regclass('tw_identity.multipart_upload_sessions') IS NOT NULL AND NOT multipart_committed_cleanup_enabled FROM tw_identity.data_intake_gate")" == t ]]
  pilot_check_roles
  admin -f tests/sql/pilot-restored-identifiers.sql
  pilot_snapshot "$source_db" "$dir/upgraded.sql"
  pg pg_dump "${pilot_connection[@]}" -d "$source_db" -Fc -f "$dir/upgraded.dump"
  pilot_check_access "$source_db"
  echo "PASS $# attachment migrations on the populated pilot with all 23 gates closed"
  pilot_check_interrupted_restore

  # Restore the old and new versions independently. Never overwrite the source.
  pilot_verify_archive "$dir/pilot.dump" "$dir/before.sql" 2
  pilot_verify_archive "$dir/upgraded.dump" "$dir/upgraded.sql" 23
  # Database archives do not roll back cluster-wide roles.
  pilot_check_roles
  pilot_snapshot "$source_db" "$dir/source-after.sql"
  cmp "$dir/upgraded.sql" "$dir/source-after.sql"
  echo 'PASS pilot archive restore, migration guard, access checks and unchanged closed checkpoint'
)
