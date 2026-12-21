#!/usr/bin/env python3
"""Generate a guarded identifier correction for independent review.

The original hosted fingerprints are never replaced with fixture fingerprints.
This script only emits SQL. It does not connect, execute or authorize a migration.
"""
import argparse
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "docs/sql/review-storage-identifier-compatibility-phase-49d8.sql"


def quoted(value, tag):
    delimiter = "$" + tag + "$"
    if delimiter in value:
        raise ValueError("Unexpected nested quote")
    return delimiter + value + delimiter


def literal(value):
    return "'" + value.replace("'", "''") + "'"


def inventory():
    source = SOURCE.read_text(encoding="utf-8")
    gate = source.split("DO $baseline$", 1)[1].split("END $baseline$;", 1)[0]
    guards = re.findall(r"^ IF NOT EXISTS\(SELECT 1 FROM pg_(?:constraint|proc) .*? END IF;", gate, re.M)
    constraints = re.findall(
        r"conrelid='([^']+)'::regclass AND conname='([^']+)' AND contype='c' AND pg_get_constraintdef\(oid\)='((?:''|[^'])*)'",
        gate,
    )
    functions = re.findall(
        r"n\.nspname='([^']+)' AND p\.proname='([^']+)' AND pg_get_function_identity_arguments\(p\.oid\)='([^']+)' AND md5\(pg_get_functiondef\(p\.oid\)\)='([a-f0-9]{32})'",
        gate,
    )
    changes = re.findall(r"^ALTER TABLE .*?;$", source, re.M)
    bodies = re.findall(
        r"^CREATE OR REPLACE FUNCTION ([a-z_0-9]+\.[a-z_0-9]+)\([\s\S]*?\bAS (\$[A-Za-z_0-9]*\$)([\s\S]*?)\2;",
        source, re.M,
    )
    if len(guards) != 8 or len(constraints) != 4 or len(functions) != 4 or len(changes) != 4 or len(bodies) != 4:
        raise ValueError("Unexpected identifier migration inventory")
    if {name for name, _, _ in bodies} != {schema+"."+name for schema,name,_,_ in functions}:
        raise ValueError("Function inventory mismatch")
    for (table, name, _), change in zip(constraints, changes):
        if not change.startswith(f"ALTER TABLE {table} DROP CONSTRAINT {name}, ADD CONSTRAINT {name} CHECK"):
            raise ValueError("Constraint identity mismatch")
    # Preserve each exact reviewed statement and historical guard, not an
    # independently rewritten approximation of its body.
    definitions = []
    for name, delimiter, body in bodies:
        match = re.search(r"^CREATE OR REPLACE FUNCTION "+re.escape(name)+r"\([\s\S]*?\bAS "+re.escape(delimiter)+re.escape(body)+re.escape(delimiter)+r";",source,re.M)
        if match is None:
            raise ValueError("Cannot recover reviewed definition")
        definitions.append((name, body, match[0]))
    return guards, constraints, functions, changes, definitions


def restricted_owner_replacement(ddl, admin="postgres", grantor="supabase_admin"):
    """One owner-context replacement; exact temporary privileges restored.
    The fixture uses an isolated non-superuser and its actual fixture grantor.
    """
    if (admin, grantor) not in (("postgres", "supabase_admin"),
                                ("pilot_identifier_admin", "fixture")):
        raise ValueError("Unexpected administrative context")
    return f""" DECLARE
  membership_before jsonb; schema_before jsonb;
  owner_oid oid; admin_oid oid;
 BEGIN
  IF session_user<>'{admin}' OR current_user<>'{admin}' THEN
   RAISE EXCEPTION 'Restricted replacement administrator mismatch' USING errcode='42501';END IF;
  SELECT oid INTO STRICT admin_oid FROM pg_roles WHERE rolname='{admin}' AND NOT rolsuper;
  SELECT oid INTO STRICT owner_oid FROM pg_roles WHERE rolname='tw_attachment_http_cleanup_owner'
   AND NOT rolsuper AND NOT rolcanlogin AND NOT rolinherit AND NOT rolcreaterole AND NOT rolbypassrls;
  SELECT to_jsonb(n) INTO STRICT schema_before FROM pg_namespace n WHERE n.nspname='tw_attachment_http_private' AND n.nspowner=admin_oid;
  SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY m.member,m.grantor),'[]'::jsonb)
   INTO membership_before FROM pg_auth_members m WHERE m.roleid=owner_oid;
  IF jsonb_array_length(membership_before)<>1
   OR NOT EXISTS(SELECT 1 FROM pg_auth_members m WHERE m.roleid=owner_oid AND m.member=admin_oid
    AND pg_get_userbyid(m.grantor)='{grantor}' AND m.admin_option AND NOT m.inherit_option AND NOT m.set_option)
   OR pg_has_role(admin_oid,owner_oid,'SET')
   OR has_schema_privilege(owner_oid,'tw_attachment_http_private','CREATE')
   OR NOT has_schema_privilege(owner_oid,'tw_attachment_http_private','USAGE')
  THEN RAISE EXCEPTION 'Restricted owner baseline mismatch' USING errcode='42501';END IF;
  -- The established 13D10K owner handoff: separate, non-inheriting,
  -- SET-only grant by the administrator, never alter the platform grant.
  GRANT tw_attachment_http_cleanup_owner TO {admin} WITH INHERIT FALSE, SET TRUE, ADMIN FALSE GRANTED BY {admin};
  GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_cleanup_owner;
  SET LOCAL ROLE tw_attachment_http_cleanup_owner;
  IF current_user<>'tw_attachment_http_cleanup_owner' OR session_user<>'{admin}' THEN
   RAISE EXCEPTION 'Restricted owner handoff failed' USING errcode='42501';END IF;
  EXECUTE {quoted(ddl, "owner_review_ddl")};
  RESET ROLE;
  REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_cleanup_owner;
  REVOKE tw_attachment_http_cleanup_owner FROM {admin} GRANTED BY {admin} RESTRICT;
  IF current_user<>'{admin}'
   OR (SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY m.member,m.grantor),'[]'::jsonb) FROM pg_auth_members m WHERE m.roleid=owner_oid) IS DISTINCT FROM membership_before
   OR (SELECT to_jsonb(n) FROM pg_namespace n WHERE n.nspname='tw_attachment_http_private') IS DISTINCT FROM schema_before
   OR pg_has_role(admin_oid,owner_oid,'SET')
   OR has_schema_privilege(owner_oid,'tw_attachment_http_private','CREATE')
  THEN RAISE EXCEPTION 'Restricted owner privileges were not restored' USING errcode='40001';END IF;
 END;"""


def guarded():
    guards, constraints, functions, changes, definitions = inventory()
    body_by_name = {name: body for name, body, _ in definitions}
    # Only the original hosted fingerprint guards may authorize the original
    # baseline. Preserve them verbatim even in a local regression.
    checks = "\n".join(guards)
    # Historical SELECT predicates use SQL alias p, not a PL/pgSQL variable.
    if any(re.search(r"\bfunction_row\b", guard) for guard in guards):
        raise ValueError("Historical guard aliases collide with catalog row variable")
    function_rows = ",\n ".join(
        "(" + ",".join([literal(schema),literal(name),literal(args),
                        quoted(body_by_name[schema+"."+name], "expected_body"),
                        literal("tw_attachment_http_cleanup_owner" if name=="recovery_observe_v2" else "postgres"),
                        "false" if name=="storage_observe_v2" else "true"]) + ")"
        for schema,name,args,_ in functions
    )
    constraint_rows = ",\n ".join(
        "(" + ",".join([literal(table),literal(name)]) + ")"
        for table,name,_ in constraints
    )
    owner_name = "tw_attachment_http_private.recovery_observe_v2"
    operations = "\n".join(
        [" EXECUTE "+quoted(ddl,"review_ddl")+";" for ddl in changes]
        + [restricted_owner_replacement(ddl) if name == owner_name
           else " EXECUTE "+quoted(ddl,"review_ddl")+";" for name,_,ddl in definitions]
    )
    return f"""DO $identifier_review$
DECLARE
 expected record; function_row pg_catalog.pg_proc%ROWTYPE;
 metadata jsonb:='{{}}'::jsonb; gate_before jsonb;
 key_name text;
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN
  RAISE EXCEPTION 'Closed administrator review required' USING errcode='42501';END IF;
 LOCK TABLE tw_identity.data_intake_gate,tw_identity.storage_attempts_v2,
  tw_identity.multipart_upload_sessions IN ACCESS EXCLUSIVE MODE;
 IF (SELECT count(*) FROM tw_identity.data_intake_gate)<>1
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$')
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value IS DISTINCT FROM 'false'::jsonb)
 THEN RAISE EXCEPTION 'Closed administrator review required' USING errcode='42501';END IF;
 SELECT to_jsonb(g) INTO STRICT gate_before FROM tw_identity.data_intake_gate g;
{checks}
 FOR expected IN SELECT * FROM (VALUES
 {function_rows}
 ) v(schema_name,function_name,args,corrected_body,owner_name,definer) LOOP
  IF (SELECT count(*) FROM pg_proc f JOIN pg_namespace n ON n.oid=f.pronamespace WHERE n.nspname=expected.schema_name AND f.proname=expected.function_name)<>1 THEN
   RAISE EXCEPTION 'Identifier function inventory mismatch' USING errcode='40001';END IF;
  SELECT f.* INTO STRICT function_row FROM pg_proc f JOIN pg_namespace n ON n.oid=f.pronamespace WHERE n.nspname=expected.schema_name AND f.proname=expected.function_name;
  IF pg_get_function_identity_arguments(function_row.oid)<>expected.args OR pg_get_userbyid(function_row.proowner)<>expected.owner_name
  OR function_row.prosecdef IS DISTINCT FROM expected.definer OR function_row.provolatile<>'v' OR function_row.prokind<>'f'
  OR function_row.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[]
  OR has_function_privilege('anon',function_row.oid,'EXECUTE') OR has_function_privilege('authenticated',function_row.oid,'EXECUTE')
  OR EXISTS(SELECT 1 FROM aclexplode(coalesce(function_row.proacl,acldefault('f',function_row.proowner))) a WHERE a.grantee=0 AND a.privilege_type='EXECUTE')
  THEN RAISE EXCEPTION 'Identifier function boundary mismatch' USING errcode='40001';END IF;
  key_name:=expected.schema_name||'.'||expected.function_name;
  metadata:=metadata||jsonb_build_object(key_name,to_jsonb(function_row)-'prosrc');
 END LOOP;
 FOR expected IN SELECT * FROM (VALUES {constraint_rows}) v(relation_name,constraint_name) LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_constraint c WHERE c.conrelid=to_regclass(expected.relation_name) AND c.conname=expected.constraint_name AND c.contype='c' AND c.convalidated)
  THEN RAISE EXCEPTION 'Identifier constraint not validated' USING errcode='40001';END IF;
 END LOOP;
{operations}
 FOR expected IN SELECT * FROM (VALUES
 {function_rows}
 ) v(schema_name,function_name,args,corrected_body,owner_name,definer) LOOP
  SELECT f.* INTO STRICT function_row FROM pg_proc f JOIN pg_namespace n ON n.oid=f.pronamespace WHERE n.nspname=expected.schema_name AND f.proname=expected.function_name;
  key_name:=expected.schema_name||'.'||expected.function_name;
  IF function_row.prosrc IS DISTINCT FROM expected.corrected_body
  OR (to_jsonb(function_row)-'prosrc') IS DISTINCT FROM metadata->key_name
  THEN RAISE EXCEPTION 'Identifier correction metadata changed' USING errcode='40001';END IF;
 END LOOP;
 FOR expected IN SELECT * FROM (VALUES {constraint_rows}) v(relation_name,constraint_name) LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_constraint c WHERE c.conrelid=to_regclass(expected.relation_name) AND c.conname=expected.constraint_name AND c.contype='c' AND c.convalidated
  AND pg_get_constraintdef(c.oid) LIKE '%BETWEEN%' AND pg_get_constraintdef(c.oid) LIKE '%512%')
  THEN
   -- PostgreSQL deparses BETWEEN as >= and <=; check the actual expression
   -- below independently of its display syntax.
   IF NOT EXISTS(SELECT 1 FROM pg_constraint c WHERE c.conrelid=to_regclass(expected.relation_name) AND c.conname=expected.constraint_name AND c.contype='c' AND c.convalidated
    AND pg_get_constraintdef(c.oid) LIKE '%length(%' AND pg_get_constraintdef(c.oid) LIKE '%>= 1%' AND pg_get_constraintdef(c.oid) LIKE '%<= 512%' AND pg_get_constraintdef(c.oid) LIKE '%[^A-Za-z0-9._-]%')
   THEN RAISE EXCEPTION 'Identifier constraint postcondition failed' USING errcode='40001';END IF;
  END IF;
 END LOOP;
 IF (SELECT to_jsonb(g) FROM tw_identity.data_intake_gate g) IS DISTINCT FROM gate_before THEN
  RAISE EXCEPTION 'Identifier gate state changed' USING errcode='40001';END IF;
END $identifier_review$;"""


def fixture(command):
    # The existing fixture has corrected canonical constraints and deliberately
    # absent legacy definitions. Never counterfeit the original hosted hashes.
    _, _, _, _, definitions = inventory()
    recovery_ddl = next(ddl for name, _, ddl in definitions
                        if name == "tw_attachment_http_private.recovery_observe_v2")
    owner_operation = restricted_owner_replacement(recovery_ddl, "pilot_identifier_admin", "fixture")
    return f"""DO $fixture_guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' THEN RAISE EXCEPTION 'Private identifier rehearsal required';END IF;
END $fixture_guard$;
SAVEPOINT identifier_review_denials;
SET LOCAL SESSION AUTHORIZATION postgres;
DO $test_identifier$
DECLARE key_name text; before_gates jsonb; saved_definition text;
BEGIN
 SELECT to_jsonb(g) INTO STRICT before_gates FROM tw_identity.data_intake_gate g;
 SELECT pg_get_functiondef('tw_identity.storage_observe_v2(uuid,uuid,text,text,text)'::regprocedure) INTO STRICT saved_definition;
 -- Positive catalog alias-resolution probe; no original hash substitution.
 DECLARE
  function_row pg_catalog.pg_proc%ROWTYPE;
 BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='tw_identity' AND p.proname='storage_observe_v2'
   AND md5(pg_get_functiondef(p.oid))=md5(saved_definition))
  THEN RAISE EXCEPTION 'Historical guard alias resolution failed';END IF;
 END;
 BEGIN
  EXECUTE {quoted(command, 'open_gate_command')};
  RAISE EXCEPTION 'Open gates admitted correction';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Closed administrator review required' THEN RAISE;END IF;
 END;
 IF (SELECT to_jsonb(g) FROM tw_identity.data_intake_gate g) IS DISTINCT FROM before_gates THEN RAISE EXCEPTION 'Denied correction changed gates';END IF;
 FOR key_name IN SELECT a.attname FROM pg_attribute a WHERE a.attrelid='tw_identity.data_intake_gate'::regclass AND a.attnum>0 AND NOT a.attisdropped AND a.attname~'enabled$' LOOP
  EXECUTE format('UPDATE tw_identity.data_intake_gate SET %I=false',key_name);
 END LOOP;
 SELECT to_jsonb(g) INTO STRICT before_gates FROM tw_identity.data_intake_gate g;
 BEGIN
  EXECUTE {quoted(command, 'drift_command')};
  RAISE EXCEPTION 'Drifted baseline admitted correction';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM<>'Constraint baseline mismatch: multipart_finished_generation' THEN RAISE;END IF;
 END;
 IF (SELECT to_jsonb(g) FROM tw_identity.data_intake_gate g) IS DISTINCT FROM before_gates
 OR pg_get_functiondef('tw_identity.storage_observe_v2(uuid,uuid,text,text,text)'::regprocedure) IS DISTINCT FROM saved_definition
 THEN RAISE EXCEPTION 'Denied correction changed reviewed state';END IF;
 RAISE NOTICE 'PASS guarded identifier correction denies open gates and drifted baseline without mutation';
END $test_identifier$;
RESET SESSION AUTHORIZATION;
ROLLBACK TO SAVEPOINT identifier_review_denials;
RELEASE SAVEPOINT identifier_review_denials;
-- Separate non-superuser rehearsal. Unlike the earlier admin fixture,
-- this models a role with ADMIN only, no inherited or SET membership.
SAVEPOINT identifier_owner_rehearsal;
CREATE ROLE pilot_identifier_admin NOLOGIN NOINHERIT CREATEROLE NOSUPERUSER NOBYPASSRLS;
ALTER SCHEMA tw_attachment_http_private OWNER TO pilot_identifier_admin;
GRANT tw_attachment_http_cleanup_owner TO pilot_identifier_admin WITH ADMIN TRUE, INHERIT FALSE, SET FALSE GRANTED BY fixture;
SET LOCAL SESSION AUTHORIZATION pilot_identifier_admin;
DO $test_owner$
DECLARE before_function jsonb;
BEGIN
 SELECT to_jsonb(p) INTO STRICT before_function FROM pg_proc p
 JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='tw_attachment_http_private' AND p.proname='recovery_observe_v2';
 BEGIN
  EXECUTE {quoted(recovery_ddl, "direct_owner_denial")};
  RAISE EXCEPTION 'Nonowner replaced restricted function directly';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
{owner_operation}
 IF (SELECT to_jsonb(p) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='tw_attachment_http_private' AND p.proname='recovery_observe_v2') IS DISTINCT FROM before_function
 THEN RAISE EXCEPTION 'Restricted function identity or metadata changed';END IF;
 RAISE NOTICE 'PASS non-superuser restricted owner handoff and exact restoration';
END $test_owner$;
RESET SESSION AUTHORIZATION;
ROLLBACK TO SAVEPOINT identifier_owner_rehearsal;
RELEASE SAVEPOINT identifier_owner_rehearsal;
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture-check", action="store_true")
    args = parser.parse_args()
    command = guarded()
    if args.fixture_check:
        print(fixture(command), end="")
    else:
        print("-- REVIEW ONLY: no authorization to execute or activate.")
        print("BEGIN;")
        print("SET LOCAL lock_timeout='5s';")
        print("SET LOCAL statement_timeout='60s';")
        print(command)
        print("COMMIT;")


if __name__ == "__main__":
    main()
