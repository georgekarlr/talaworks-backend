#!/usr/bin/env bash
# Sourced by the pilot runner after the staff races. No external connection settings.
# Both databases live inside one throwaway cluster with the same synthetic roles.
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

run_pilot_restore() (
  set -euo pipefail
  local -a pilot_connection=(-h "$work/socket" -p 55432 -U fixture -w)
  local dir="$work/restore" candidate=docs/sql/d2-attachment-planning-candidate.sql
  local source_db=pilot_staff_races target_db=pilot_restored
  local draft org grp rev receipt id
  restored() { pg psql -X -q -v ON_ERROR_STOP=1 "${pilot_connection[@]}" -d "$target_db" "$@"; }

  [[ "$(admin -Atc "SELECT current_user||':'||current_database()||':'||current_setting('listen_addresses')")" == 'fixture:pilot_staff_races:' ]]
  [[ "$(admin -Atc 'SHOW data_directory')" == "$work/data" ]]
  mkdir -m 700 "$dir"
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
  admin -f "$candidate"
  [[ "$(admin -Atc "SELECT count(*) FROM tw_identity.data_intake_gate WHERE singleton AND NOT enabled AND NOT processing_enabled AND NOT attachment_planning_enabled AND to_regclass('tw_identity.attachment_destinations') IS NOT NULL")" == 1 ]]

  # Never overwrite the migrated database. Restore atomically into an empty sibling.
  admin -c 'CREATE DATABASE pilot_restored TEMPLATE template0'
  pg pg_restore "${pilot_connection[@]}" -d "$target_db" --single-transaction --exit-on-error "$dir/pilot.dump"
  pilot_snapshot "$target_db" "$dir/after.sql"
  cmp "$dir/before.sql" "$dir/after.sql"
  [[ "$(restored -Atc "SELECT count(*) FROM tw_identity.data_intake_gate WHERE singleton AND NOT enabled AND NOT processing_enabled AND to_regclass('tw_identity.attachment_destinations') IS NULL")" == 1 ]]

  # Exercise the restored RPCs under real database roles. Reopening and closing
  # the case are transaction-local so the recovered checkpoint remains frozen.
  restored -v receipt="$receipt" <<SQL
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
  pilot_snapshot "$target_db" "$dir/verified.sql"
  cmp "$dir/before.sql" "$dir/verified.sql"
  admin -c 'DROP DATABASE pilot_restored'
  echo 'PASS pilot archive restore, migration guard, access checks and unchanged closed checkpoint'
)
