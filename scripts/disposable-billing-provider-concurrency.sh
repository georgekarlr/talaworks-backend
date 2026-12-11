#!/usr/bin/env bash
# Sourced only inside the disposable provider-admission runner.
# All keys, signatures and requests below belong to the temporary fixture.
run_billing_provider_concurrency() {
  local first second short_proof expiry proof_sql
  admin -Atc "select current_database()||':'||current_setting('listen_addresses')" | grep -Fxq 'talaworks_billing_provider_fixture:'
  admin <<'SQL'
INSERT INTO tw_billing_private.provider_edge_config_v1 VALUES(true,decode(repeat('1d',32),'hex'),1);
GRANT EXECUTE ON FUNCTION public.tw_billing_provider_admit_v1(text,text) TO anon;
SQL
  reset_provider_fixture() {
    admin -qAtc "TRUNCATE tw_billing_private.provider_edge_nonce_v1,tw_billing_private.provider_edge_window_v1; UPDATE tw_billing_private.provider_edge_config_v1 SET key_material=decode(repeat('1d',32),'hex'),starts_per_minute=1;" >/dev/null
    # Leave ample room for both transactions within the same DB-clock minute.
    admin -qAtc "SELECT pg_sleep(CASE WHEN extract(epoch FROM clock_timestamp())::bigint%60>=45 THEN 61-extract(epoch FROM clock_timestamp())::bigint%60 ELSE 0 END);" >/dev/null
  }
  make_provider_proof() {
    local ttl="$1"
    admin -qAtc "WITH input AS (SELECT floor(extract(epoch FROM clock_timestamp()))::bigint+$ttl AS expiry,gen_random_uuid() AS nonce), envelope AS (SELECT expiry,jsonb_build_object('version',1,'expiresAt',expiry,'nonce',nonce)::text AS e FROM input) SELECT expiry||'|'||format('SET LOCAL SESSION AUTHORIZATION authenticator; SET LOCAL ROLE anon; SELECT public.tw_billing_provider_admit_v1(%L,%L);',e,encode(extensions.hmac(convert_to('talaworks-billing-provider-admission-v1'||chr(10)||e,'UTF8'),decode(repeat('1d',32),'hex'),'sha256'),'hex')) FROM envelope;"
  }
  assert_provider_state() {
    local count="$1" used="$2"
    [[ "$(admin -qAtc "SELECT count(*) FROM tw_billing_private.provider_edge_nonce_v1")" == "$count" ]]
    [[ "$(admin -qAtc "SELECT coalesce((SELECT used FROM tw_billing_private.provider_edge_window_v1 WHERE singleton),0)")" == "$used" ]]
  }
  wait_for_provider_expiry() {
    admin -qAtc "SELECT pg_sleep(greatest(0,$expiry-extract(epoch FROM clock_timestamp())+0.05))" >/dev/null
  }
  reset_provider_fixture
  first="$(make_provider_proof 30)"; first="$(cut -d '|' -f2- <<< "$first")"
  second="$(make_provider_proof 30)"; second="$(cut -d '|' -f2- <<< "$second")"
  disposable_race provider-budget "$first" "$second" success ""
  grep -Fxq t "$work/race-provider-budget/first.log"
  grep -Fxq f "$work/race-provider-budget/second.log"
  assert_provider_state 2 1

  reset_provider_fixture
  first="$(make_provider_proof 30)"; first="$(cut -d '|' -f2- <<< "$first")"
  disposable_race provider-replay "$first" "$first" 42501 "Provider admission replay denied"
  grep -Fxq t "$work/race-provider-replay/first.log"
  assert_provider_state 1 1

  reset_provider_fixture
  # Generate the short-lived proof inside the race subshell after the
  # first transaction is holding the config lock, not before it starts.
  prepare_provider_expiry() {
    short_proof="$(make_provider_proof 2)"
    expiry="$(cut -d '|' -f1 <<< "$short_proof")"
    proof_sql="$(cut -d '|' -f2- <<< "$short_proof")"
    [[ "$expiry" =~ ^[0-9]+$ && -n "$proof_sql" ]]
    second="$proof_sql"
  }
  disposable_race provider-expired-wait "SELECT singleton FROM tw_billing_private.provider_edge_config_v1 WHERE singleton FOR UPDATE;" "" 42501 "Provider admission expired" wait_for_provider_expiry prepare_provider_expiry
  assert_provider_state 0 0

  reset_provider_fixture
  second="$(make_provider_proof 30)"; second="$(cut -d '|' -f2- <<< "$second")"
  disposable_race provider-key-rotation "UPDATE tw_billing_private.provider_edge_config_v1 SET key_material=decode(repeat('2e',32),'hex') WHERE singleton;" "$second" 42501 "Provider admission key changed"
  assert_provider_state 0 0

  # Lock timeout is intentionally tested with a held config row, not elapsed
  # time alone; disposable_race observes the actual wait first.
  reset_provider_fixture
  second="$(make_provider_proof 30)"; second="$(cut -d '|' -f2- <<< "$second")"
  wait_for_provider_lock_timeout() { sleep 3.5; }
  disposable_race provider-lock-timeout "SELECT singleton FROM tw_billing_private.provider_edge_config_v1 WHERE singleton FOR UPDATE;" "$second" 55P03 "canceling statement due to lock timeout" wait_for_provider_lock_timeout
  assert_provider_state 0 0

  admin <<'SQL'
REVOKE EXECUTE ON FUNCTION public.tw_billing_provider_admit_v1(text,text) FROM anon;
TRUNCATE tw_billing_private.provider_edge_nonce_v1,tw_billing_private.provider_edge_window_v1,tw_billing_private.provider_edge_config_v1;
DO $closed$ BEGIN
 IF has_function_privilege('anon','public.tw_billing_provider_admit_v1(text,text)','EXECUTE') OR EXISTS(SELECT 1 FROM tw_billing_private.provider_edge_config_v1) THEN
  RAISE EXCEPTION 'Provider race fixture access or key escaped cleanup';
 END IF;
END $closed$;
SQL
  echo "F.4 provider admission concurrency: five observed-lock scenarios passed."
}
