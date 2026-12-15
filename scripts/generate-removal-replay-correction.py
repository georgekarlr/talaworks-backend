#!/usr/bin/env python3
"""Generate reviewed removal-only transaction or disposable rehearsal.
No connection, credentials, automatic apply or migration history mutation.
The normal output requires separate explicit migration authorization.
"""
import argparse
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SQL = ROOT / "docs/sql"
NAME = "tw_identity.record_committed_draft_removal_v3"
SIGNATURE = NAME + "(uuid,uuid,text,boolean)"


def definition(path):
    source = path.read_text(encoding="utf-8")
    matches = list(re.finditer(
        r"^CREATE OR REPLACE FUNCTION " + re.escape(NAME) + r"\(",
        source, re.M,
    ))
    if len(matches) != 1:
        raise ValueError("Expected exactly one removal definition")
    tail = source[matches[0].start():]
    end = re.search(r"^END \$finish\$;", tail, re.M)
    if end is None:
        raise ValueError("Missing removal terminator")
    return tail[:end.end()]


def definitions():
    before = definition(SQL / "hosted-atomic-removal-finalization-13d20f.sql")
    after = definition(SQL / "review-removal-replay-alias-phase-49d11.sql")
    old = """FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.attachment_reservations r ON r.id=a.applicant_reservation_id
    WHERE a.attempt_id=j.attempt_id AND r.id=j.reservation_id AND a.cleaned_at=j.observed_at AND r.released_at=j.observed_at AND r.release_reason='verified_absent' AND r.cleanup_key=j.job_id"""
    new = """FROM tw_identity.storage_attempts_v2 stored_attempt JOIN tw_identity.attachment_reservations stored_reservation ON stored_reservation.id=stored_attempt.applicant_reservation_id
    WHERE stored_attempt.attempt_id=j.attempt_id AND stored_reservation.id=j.reservation_id AND stored_attempt.cleaned_at=j.observed_at AND stored_reservation.released_at=j.observed_at AND stored_reservation.release_reason='verified_absent' AND stored_reservation.cleanup_key=j.job_id"""
    if before.count(old) != 1 or before.replace(old, new) != after:
        raise ValueError("Correction is no longer alias-only")
    return before, after


def body(ddl):
    return ddl.split("$finish$", 2)[1]


def quoted(value, tag):
    delimiter = "$" + tag + "$"
    if delimiter in value:
        raise ValueError("Unexpected nested delimiter")
    return delimiter + value + delimiter


def guarded(before, after):
    return f"""DO $review_removal$
DECLARE
 original pg_catalog.pg_proc%ROWTYPE;
 replacement pg_catalog.pg_proc%ROWTYPE;
 gates_before jsonb;
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN
  RAISE EXCEPTION 'Closed administrator review required' USING errcode='42501';
 END IF;
 LOCK TABLE tw_identity.data_intake_gate,tw_identity.storage_removal_jobs_v3,
  tw_identity.storage_attempts_v2,tw_identity.attachment_reservations,
  tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
 IF (SELECT count(*) FROM tw_identity.data_intake_gate)<>1
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$')
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value IS DISTINCT FROM 'false'::jsonb)
 THEN RAISE EXCEPTION 'Closed administrator review required' USING errcode='42501';END IF;
 -- A pending provider-side removal may not cross this correction boundary.
 IF EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 WHERE state IN ('spent','unknown'))
 THEN RAISE EXCEPTION 'Unresolved removal dispatch requires separate review' USING errcode='40001';END IF;
 SELECT to_jsonb(g) INTO STRICT gates_before FROM tw_identity.data_intake_gate g;
 IF (SELECT count(*) FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='tw_identity' AND p.proname='record_committed_draft_removal_v3')<>1
 THEN RAISE EXCEPTION 'Removal function baseline mismatch' USING errcode='40001';END IF;
 SELECT * INTO STRICT original FROM pg_catalog.pg_proc WHERE oid=to_regprocedure('{SIGNATURE}');
 IF original.prosrc IS DISTINCT FROM {quoted(body(before), 'original_body')}
 OR pg_get_userbyid(original.proowner)<>'postgres'
 OR original.prosecdef OR original.provolatile<>'v' OR original.prokind<>'f'
 OR original.prorettype<>'void'::regtype
 OR original.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[]
 OR pg_get_function_identity_arguments(original.oid)<>'p_job uuid, p_dispatch uuid, p_digest text, p_observed boolean'
 OR has_function_privilege('anon',original.oid,'EXECUTE')
 OR has_function_privilege('authenticated',original.oid,'EXECUTE')
 OR EXISTS(SELECT 1 FROM aclexplode(coalesce(original.proacl,acldefault('f',original.proowner))) acl
 WHERE acl.privilege_type='EXECUTE' AND acl.grantee<>original.proowner)
 THEN RAISE EXCEPTION 'Removal function baseline mismatch' USING errcode='40001';END IF;
 EXECUTE {quoted(after, 'replacement_ddl')};
 SELECT * INTO STRICT replacement FROM pg_catalog.pg_proc WHERE oid=original.oid;
 IF replacement.prosrc IS DISTINCT FROM {quoted(body(after), 'corrected_body')}
 OR (to_jsonb(replacement)-'prosrc') IS DISTINCT FROM (to_jsonb(original)-'prosrc')
 OR (SELECT to_jsonb(g) FROM tw_identity.data_intake_gate g) IS DISTINCT FROM gates_before
 THEN RAISE EXCEPTION 'Removal correction postcondition failed' USING errcode='40001';END IF;
END $review_removal$;"""


def fixture(before, after, command):
    return f"""-- Disposable only; caller has an enclosing rollback transaction.
DO $fixture_guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 WHERE state='observed')
 THEN RAISE EXCEPTION 'Private removal rehearsal required';END IF;
END $fixture_guard$;
SAVEPOINT removal_migration_rehearsal;
ALTER FUNCTION {SIGNATURE} OWNER TO postgres;
SET LOCAL SESSION AUTHORIZATION postgres;
DO $exercise_migration$
DECLARE key_name text; j tw_identity.storage_removal_jobs_v3%rowtype;
 old_used bigint; old_reserved bigint; saved_job jsonb; oid_before oid;
BEGIN
 BEGIN
  EXECUTE {quoted(command, 'guarded_open')};
  RAISE EXCEPTION 'open gate correction accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Closed administrator review required' THEN RAISE;END IF;
 END;
 FOR key_name IN SELECT a.attname FROM pg_attribute a WHERE a.attrelid='tw_identity.data_intake_gate'::regclass AND a.attnum>0 AND NOT a.attisdropped AND a.attname~'enabled$' LOOP
  EXECUTE format('UPDATE tw_identity.data_intake_gate SET %I=false',key_name);
 END LOOP;
 -- Fixture has completed the earlier removal. Refuse any unknown work;
 -- do not erase, finalize or repair an unresolved row to make this pass.
 IF EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 WHERE state IN ('spent','unknown')) THEN
  RAISE EXCEPTION 'Unexpected unresolved removal fixture';
 END IF;
 BEGIN
  EXECUTE {quoted(command, 'guarded_corrected')};
  RAISE EXCEPTION 'already corrected body accepted as original';
 EXCEPTION WHEN serialization_failure THEN
  IF SQLERRM<>'Removal function baseline mismatch' THEN RAISE;END IF;
 END;
 EXECUTE {quoted(before, 'historical_ddl')};
 oid_before:=to_regprocedure('{SIGNATURE}');
 EXECUTE {quoted(command, 'guarded_original')};
 IF to_regprocedure('{SIGNATURE}') IS DISTINCT FROM oid_before
 OR (SELECT prosrc FROM pg_proc WHERE oid=oid_before) IS DISTINCT FROM {quoted(body(after), 'after_body')}
 THEN RAISE EXCEPTION 'Correction did not preserve function identity';END IF;
 SELECT * INTO STRICT j FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=current_setting('pilot.removal_job')::uuid AND state='observed';
 saved_job:=to_jsonb(j);
 SELECT used_bytes,reserved_bytes INTO STRICT old_used,old_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=j.org_id;
 PERFORM tw_identity.record_committed_draft_removal_v3(j.job_id,j.dispatch_id,j.observation_digest,true);
 IF (SELECT to_jsonb(x) FROM tw_identity.storage_removal_jobs_v3 x WHERE x.job_id=j.job_id) IS DISTINCT FROM saved_job
 OR NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=j.org_id AND used_bytes=old_used AND reserved_bytes=old_reserved)
 THEN RAISE EXCEPTION 'Corrected replay changed history or meter';END IF;
 RAISE NOTICE 'PASS guarded alias-only correction: open and already-corrected denial, exact baseline, preserved identity, replay and accounting';
END $exercise_migration$;
RESET SESSION AUTHORIZATION;
ROLLBACK TO SAVEPOINT removal_migration_rehearsal;
RELEASE SAVEPOINT removal_migration_rehearsal;
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture-check", action="store_true")
    args = parser.parse_args()
    before, after = definitions()
    command = guarded(before, after)
    if args.fixture_check:
        print(fixture(before, after, command), end="")
    else:
        print("-- REVIEW ONLY: not authorization to execute or activate.")
        print("BEGIN;")
        print("SET LOCAL lock_timeout='5s';")
        print("SET LOCAL statement_timeout='45s';")
        print(command)
        print("COMMIT;")


if __name__ == "__main__":
    main()
