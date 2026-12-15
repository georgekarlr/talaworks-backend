#!/usr/bin/env bash
# Only sourced by the freshly initialized socket-only disposable runner.
# Uses its admin helper; no standalone connection or production settings.
run_pilot_quota_concurrency() {
  local org g1 g2 invoice first second first_key second_key first_claim second_claim
  local row_before count_before replay1 replay2
  [[ "$(admin -Atc "SELECT current_user||':'||current_database()||':'||current_setting('listen_addresses')")" == 'fixture:postgres:' ]]
  IFS='|' read -r org g1 g2 invoice < <(admin -Atc 'SELECT org_id,first_group,second_group,invoice_id FROM pilot_quota_race.state WHERE singleton')
  for id in "$org" "$g1" "$g2" "$invoice"; do [[ "$id" =~ ^[0-9a-f-]{36}$ ]]; done
  [[ "$g1" != "$g2" ]]
  first_key=49e00000-0000-4000-8000-000000000001
  second_key=49e00000-0000-4000-8000-000000000002
  first_claim="SET LOCAL ROLE authenticated; SET LOCAL request.jwt.claims='{\"sub\":\"49800000-0000-4000-8000-000000000002\",\"session_id\":\"49900000-0000-4000-8000-000000000002\"}';"
  second_claim="SET LOCAL ROLE authenticated; SET LOCAL request.jwt.claims='{\"sub\":\"49800000-0000-4000-8000-000000000003\",\"session_id\":\"49900000-0000-4000-8000-000000000003\"}';"
  # Offset is artificial pressure, not an actual physical GB.
  # Recompute from real rows after every scenario using the existing helper.
  audit_meter() {
    admin -q <<SQL
\i tests/sql/hosted-pilot-quota-meter-assertion.sql
DO \$audit\$ DECLARE s pilot_quota_race.state%rowtype; BEGIN
 SELECT * INTO STRICT s FROM pilot_quota_race.state;
 PERFORM pg_temp.assert_pilot_meter(s.org_id,s.offset_bytes);
 IF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=s.org_id AND used_bytes+reserved_bytes>limit_bytes) THEN RAISE EXCEPTION 'discretionary capacity exceeded'; END IF;
END \$audit\$;
SQL
  }
  set_headroom() {
    local remaining="$1"
    [[ "$remaining" =~ ^[0-9]+$ ]]
    admin -q <<SQL
BEGIN;
UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=q.used_bytes-s.offset_bytes
 FROM pilot_quota_race.state s WHERE q.org_id=s.org_id;
UPDATE pilot_quota_race.state s SET offset_bytes=q.limit_bytes-q.used_bytes-q.reserved_bytes-$remaining
 FROM tw_identity.organization_database_quota_v1 q WHERE q.org_id=s.org_id;
UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=q.used_bytes+s.offset_bytes
 FROM pilot_quota_race.state s WHERE q.org_id=s.org_id;
COMMIT;
SQL
    audit_meter
  }
  # Trigger-specific contention: updates on distinct real group settings rows
  # do not take the RPC's organization row lock. Both need the same quota row.
  # Each update grows instructions by 96 bytes; only one fits 100 bytes.
  set_headroom 100
  first="UPDATE tw_identity.group_intake_settings SET instructions=repeat('a',100) WHERE org_id='$org' AND group_id='$g1';"
  second="UPDATE tw_identity.group_intake_settings SET instructions=repeat('b',100) WHERE org_id='$org' AND group_id='$g2';"
  disposable_race pilot-meter-cross-group "$first" "$second" 23514 "Organization database capacity unavailable"
  [[ "$(admin -Atc "SELECT length(instructions) FROM tw_identity.group_intake_settings WHERE group_id='$g1'")" == 100 ]]
  [[ "$(admin -Atc "SELECT instructions FROM tw_identity.group_intake_settings WHERE group_id='$g2'")" == seed ]]
  audit_meter

  # End-to-end race via authenticated public RPCs. The existing organization
  # lock may serialize requests even before the accounting trigger lock.
  # One ordinary draft (<40 KiB including 32 KiB hold) fits, two do not.
  set_headroom 40000
  first="$first_claim SELECT public.tw_d1_create_draft('$org','$g1',1,'$first_key')->>'submissionId';"
  second="$second_claim SELECT public.tw_d1_create_draft('$org','$g2',1,'$second_key')->>'submissionId';"
  disposable_race pilot-cross-group-draft "$first" "$second" 23514 "Organization database capacity unavailable"
  [[ "$(admin -Atc "SELECT count(*) FROM tw_identity.data_submissions WHERE org_id='$org'")" == 1 ]]
  [[ "$(admin -Atc "SELECT count(*) FROM tw_identity.database_case_completion_v1 WHERE org_id='$org' AND remaining_bytes=32768")" == 1 ]]
  [[ "$(admin -Atc "SELECT count(*) FROM tw_identity.data_submissions WHERE creation_key='$second_key'")" == 0 ]]
  audit_meter

  # Lost-response replay after concurrent pressure: one original key, one
  # actual draft/hold. Do not assert success merely from exit code.
  row_before="$(admin -Atc "SELECT id FROM tw_identity.data_submissions WHERE org_id='$org' AND creation_key='$first_key'")"
  disposable_race pilot-replay "$first" "$first" success ""
  grep -Fxq "$row_before" "$work/race-pilot-replay/first.log"
  grep -Fxq "$row_before" "$work/race-pilot-replay/second.log"
  [[ "$(admin -Atc "SELECT count(*) FROM tw_identity.data_submissions WHERE org_id='$org'")" == 1 ]]
  audit_meter

  # Expire the synthetic paid term while a new request waits on the quota
  # row, after giving it adequate headroom. The VOLATILE paid predicate must
  # see the committed expiry, not the snapshot before waiting.
  set_headroom 100000
  first="SELECT org_id FROM tw_identity.organization_database_quota_v1 WHERE org_id='$org' FOR UPDATE; UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()-interval '1 minute' WHERE invoice_id='$invoice';"
  disposable_race pilot-term-expiry "$first" "$second" 42501 "Current organization subscription required"
  [[ "$(admin -Atc "SELECT count(*) FROM tw_identity.data_submissions WHERE org_id='$org'")" == 1 ]]
  [[ "$(admin -Atc "SELECT reserved_bytes FROM tw_identity.organization_database_quota_v1 WHERE org_id='$org'")" == 32768 ]]
  audit_meter
  echo "PASS four observed-lock pilot quota scenarios: direct trigger, authenticated draft admission, idempotent replay, paid-term expiry"
}
