#!/usr/bin/env bash
# Sourced inside the disposable pilot clone. All actions use authenticated RPCs.
pilot_staff_session() {
  local suffix="$1"
  printf "SET LOCAL ROLE authenticated; SET LOCAL request.jwt.claims='{\"sub\":\"49000000-0000-4000-8000-00000000000%s\",\"session_id\":\"49100000-0000-4000-8000-00000000000%s\"}';" "$suffix" "$suffix"
}

run_pilot_staff_concurrency() {
  local org grp draft rev id owner staff applicant target approve revoke grant_role
  [[ "$(admin -Atc "SELECT current_user||':'||current_database()||':'||current_setting('listen_addresses')")" == 'fixture:pilot_staff_races:' ]]
  IFS='|' read -r org grp draft rev < <(admin -Atc "SELECT org_id,group_id,id,revision FROM tw_identity.data_submissions WHERE status='submitted'")
  for id in "$org" "$grp" "$draft"; do [[ "$id" =~ ^[0-9a-f-]{36}$ ]]; done
  [[ "$rev" =~ ^[1-9][0-9]*$ ]]
  owner="$(pilot_staff_session 1)"
  applicant="$(pilot_staff_session 2)"
  staff="$(pilot_staff_session 4)"
  target=49000000-0000-4000-8000-000000000004
  grant_role="public.tw_c3_group_directory_command('$org','$grp',(public.tw_c3_group_directory_detail('$org','$grp')->'group'->>'revision')::int"
  revoke="$owner SELECT $grant_role,'revoke_role','$target',NULL);"
  approve="$staff SELECT public.tw_d1_staff_command('$org','$grp','$draft',$rev,'approve','Reviewed');"

  disposable_race pilot-revoke-first "$revoke" "$approve" 42501 'Access denied'
  admin <<SQL
DO \$\$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM tw_identity.data_submissions WHERE id='$draft' AND revision=$rev)
    OR NOT EXISTS (SELECT 1 FROM tw_identity.data_case_workflow WHERE submission_id='$draft' AND state='in_review' AND decision IS NULL)
    OR EXISTS (SELECT 1 FROM tw_identity.data_case_events WHERE submission_id='$draft' AND state='approved')
    OR EXISTS (SELECT 1 FROM tw_identity.audit WHERE target_id='$draft' AND event='data_case_approve')
 THEN RAISE EXCEPTION 'Denied approval changed the case'; END IF;
END \$\$;
BEGIN;
$owner
SELECT $grant_role,'assign_role','$target','Approver');
COMMIT;
SQL

  disposable_race pilot-approve-first "$approve" "$revoke" success ''
  admin <<SQL
DO \$\$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM tw_identity.data_submissions WHERE id='$draft' AND revision=$rev+1)
    OR (SELECT count(*) FROM tw_identity.data_case_events WHERE submission_id='$draft' AND state='approved' AND actor_id='$target')<>1
    OR (SELECT count(*) FROM tw_identity.audit WHERE target_id='$draft' AND event='data_case_approve' AND actor_id='$target')<>1
 THEN RAISE EXCEPTION 'Approval revision or attribution mismatch'; END IF;
END \$\$;
BEGIN;
$staff
DO \$\$
BEGIN
 IF public.tw_d1_received('$org')->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Revoked staff retained inbox access'; END IF;
 BEGIN PERFORM public.tw_d1_staff_detail('$org','$grp','$draft'); RAISE EXCEPTION 'Revoked staff retained detail access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.tw_d1_staff_command('$org','$grp','$draft',$rev+1,'close','Denied'); RAISE EXCEPTION 'Revoked staff closed case'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END \$\$;
ROLLBACK;
BEGIN;
$applicant
DO \$\$
BEGIN
 IF public.tw_d1_received('$org')->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Applicant retained staff access'; END IF;
 IF public.tw_d1_my_history('$draft')->'workflow'->>'decision' IS DISTINCT FROM 'approved' THEN RAISE EXCEPTION 'Applicant decision missing'; END IF;
END \$\$;
ROLLBACK;
SQL
  echo 'PASS staff revocation and approval in both lock orders'
}
