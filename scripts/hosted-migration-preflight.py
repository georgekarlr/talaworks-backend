#!/usr/bin/env python3
"""Emit a read-only migration baseline assessment; never connect or apply SQL.

Default output is a read-only transaction. --query-only emits the same single
SELECT for a read-only connector. --fixture-check is for the disposable pilot
runner only, and asserts that its already-corrected bodies cannot be mistaken
for an original hosted baseline.
"""
import argparse
import hashlib
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SQL = ROOT / "docs/sql"
IDENTIFIER = SQL / "review-storage-identifier-compatibility-phase-49d8.sql"
REPLAY = SQL / "review-removal-replay-alias-phase-49d11.sql"
HISTORY = SQL / "hosted-atomic-removal-finalization-13d20f.sql"


def literal(value):
    return "NULL" if value is None else "'" + value.replace("'", "''") + "'"


def body(source, name):
    matches = list(re.finditer(
        r"^[ \t]*CREATE (?:OR REPLACE )?FUNCTION " + re.escape(name) + r"\(",
        source, re.I | re.M,
    ))
    if len(matches) != 1:
        raise ValueError(f"Expected unique definition of {name}")
    tail = source[matches[0].start():]
    opening = re.search(r"\bAS\s+(\$(?:[A-Za-z_][A-Za-z_0-9]*)?\$)", tail, re.I)
    if opening is None:
        raise ValueError(f"Missing dollar quote: {name}")
    return tail[opening.end():tail.index(opening[1], opening.end())].strip(" \n\r\t")


def digest(value):
    return hashlib.md5(value.encode("utf-8"), usedforsecurity=False).hexdigest()


def inventory():
    source = IDENTIFIER.read_text(encoding="utf-8")
    corrected = REPLAY.read_text(encoding="utf-8")
    original = HISTORY.read_text(encoding="utf-8")
    constraints = re.findall(
        r"conrelid='([^']+)'::regclass AND conname='([^']+)' AND contype='c' AND pg_get_constraintdef\(oid\)='((?:''|[^'])*)'",
        source,
    )
    functions = re.findall(
        r"n\.nspname='([^']+)' AND p\.proname='([^']+)' AND pg_get_function_identity_arguments\(p\.oid\)='([^']+)' AND md5\(pg_get_functiondef\(p\.oid\)\)='([a-f0-9]{32})'",
        source,
    )
    if len(constraints) != 4 or len(functions) != 4:
        raise ValueError("Identifier migration baseline inventory changed")
    rows = []
    for schema, name, arguments, baseline in functions:
        qname = schema + "." + name
        owner = "tw_attachment_http_cleanup_owner" if name == "recovery_observe_v2" else "postgres"
        rows.append((schema, name, arguments, baseline, None,
                     digest(body(source, qname)), owner, name != "storage_observe_v2", name != "storage_observe_v2"))
    name = "record_committed_draft_removal_v3"
    qname = "tw_identity." + name
    before, after = body(original, qname), body(corrected, qname)
    if before == after:
        raise ValueError("Replay correction no longer differs from historical source")
    rows.append(("tw_identity", name, "p_job uuid, p_dispatch uuid, p_digest text, p_observed boolean",
                 None, digest(before), digest(after), "postgres", False, True))
    if len({(r[0], r[1]) for r in rows}) != 5 or len({(r[0], r[1]) for r in constraints}) != 4:
        raise ValueError("Duplicate expected catalog object")
    return rows, [(table, name, definition.replace("''", "'")) for table, name, definition in constraints]


def values(rows):
    return ",\n ".join("(" + ",".join(
        ("true" if v else "false") if isinstance(v, bool) else literal(v)
        for v in row) + ")" for row in rows)


def query(fixture=False):
    functions, constraints = inventory()
    final = """SELECT jsonb_build_object(
 'gate_snapshot', to_jsonb(g),
 'function_checks', (SELECT jsonb_agg(to_jsonb(f) ORDER BY function_name) FROM function_checks f),
 'constraint_checks', (SELECT jsonb_agg(to_jsonb(c) ORDER BY relation_name,constraint_name) FROM constraint_checks c),
 'original_baseline_ready_for_review', ready,
 'migration_authorized', false
) AS preflight FROM assessment CROSS JOIN gate_snapshot g"""
    if fixture:
        final = """SELECT NOT ready
 AND (SELECT count(*) FROM function_checks WHERE body_state='corrected_body' AND function_name IN ('storage_observe_v2','recovery_observe_v2','record_committed_draft_removal_v3'))=3
 AND (SELECT count(*) FROM function_checks WHERE body_state='missing_or_overloaded' AND function_name IN ('multipart_record_evidence','multipart_record_started'))=2
 AND (SELECT count(*) FROM constraint_checks)=4
 AND (SELECT enabled_count FROM gate_snapshot)>0 AS preflight_fixture_ok
 FROM assessment"""
    return f"""WITH expected_functions(schema_name,function_name,args,baseline_def_md5,baseline_body_md5,corrected_body_md5,expected_owner,expected_definer,owner_only) AS (VALUES
 {values(functions)}
), expected_constraints(relation_name,constraint_name,baseline_definition) AS (VALUES
 {values(constraints)}
), function_checks AS (
 SELECT e.schema_name,e.function_name,e.args,
 CASE WHEN count(p.oid)<>1 THEN 'missing_or_overloaded'
 WHEN bool_and(pg_get_function_identity_arguments(p.oid)=e.args) IS NOT TRUE THEN 'signature_mismatch'
 WHEN bool_and(md5(pg_get_functiondef(p.oid))=e.baseline_def_md5
 OR md5(btrim(p.prosrc,E' \\n\\r\\t'))=e.baseline_body_md5) IS TRUE THEN 'original_baseline'
 WHEN bool_and(md5(btrim(p.prosrc,E' \\n\\r\\t'))=e.corrected_body_md5) IS TRUE THEN 'corrected_body'
 ELSE 'unreviewed_body' END AS body_state,
 coalesce(count(p.oid)=1 AND bool_and(pg_get_userbyid(p.proowner)=e.expected_owner
 AND p.prosecdef=e.expected_definer AND p.provolatile='v'
 AND p.proconfig=ARRAY['search_path=""']::text[]
 AND NOT has_function_privilege('anon',p.oid,'EXECUTE')
 AND NOT has_function_privilege('authenticated',p.oid,'EXECUTE')
 AND NOT EXISTS(SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
 WHERE acl.privilege_type='EXECUTE' AND (acl.grantee=0 OR acl.is_grantable
 OR (acl.grantee<>p.proowner AND (e.owner_only OR pg_get_userbyid(acl.grantee)<>'tw_attachment_http_owner'))))
 AND (SELECT count(*) FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
 WHERE acl.privilege_type='EXECUTE')=CASE WHEN e.owner_only THEN 1 ELSE 2 END
 AND EXISTS(SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
 WHERE acl.privilege_type='EXECUTE' AND acl.grantee=p.proowner)),false) AS boundary_matches
 FROM expected_functions e LEFT JOIN pg_namespace n ON n.nspname=e.schema_name
 LEFT JOIN pg_proc p ON p.pronamespace=n.oid AND p.proname=e.function_name
 GROUP BY e.schema_name,e.function_name,e.args,e.baseline_def_md5,e.baseline_body_md5,e.corrected_body_md5,e.expected_owner,e.expected_definer,e.owner_only
), constraint_checks AS (
 SELECT e.relation_name,e.constraint_name,
 CASE WHEN count(c.oid)<>1 THEN 'missing_or_ambiguous'
 WHEN bool_and(c.convalidated AND c.contype='c' AND pg_get_constraintdef(c.oid)=e.baseline_definition) IS TRUE THEN 'original_baseline'
 ELSE 'not_original_baseline_review_required' END AS constraint_state
 FROM expected_constraints e LEFT JOIN pg_constraint c
 ON c.conrelid=to_regclass(e.relation_name) AND c.conname=e.constraint_name
 GROUP BY e.relation_name,e.constraint_name,e.baseline_definition
), gate_snapshot AS (
 SELECT (SELECT count(*) FROM tw_identity.data_intake_gate) AS row_count,
 (SELECT count(*) FROM tw_identity.data_intake_gate WHERE singleton) AS singleton_count,
 count(*) FILTER (WHERE j.key~'enabled$') AS gate_count,
 coalesce(array_agg(j.key ORDER BY j.key) FILTER (WHERE j.key~'enabled$'),ARRAY[]::text[])
 = ARRAY['approval_output_downloads_enabled','approval_output_enabled','attachment_cleanup_enabled','attachment_downloads_enabled','attachment_pages_enabled','attachment_planning_enabled','attachment_reservations_enabled','attachment_transfers_enabled','byos_cleanup_worker_enabled','byos_enabled','draft_attachment_pages_enabled','enabled','file_lifecycle_enabled','managed_cleanup_worker_enabled','multipart_cleanup_enabled','multipart_commit_enabled','multipart_committed_cleanup_enabled','multipart_sessions_enabled','processing_enabled','released_output_pages_enabled','staff_output_cleanup_worker_enabled','staff_output_pages_enabled','staff_output_transfers_enabled']::text[] AS exact_gate_inventory,
 count(*) FILTER (WHERE j.key~'enabled$' AND j.value IS DISTINCT FROM 'false'::jsonb) AS not_closed_count,
 count(*) FILTER (WHERE j.key~'enabled$' AND j.value='true'::jsonb) AS enabled_count,
 coalesce(jsonb_agg(j.key ORDER BY j.key) FILTER (WHERE j.key~'enabled$' AND j.value='true'::jsonb),'[]'::jsonb) AS enabled_gate_names
 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j
 WHERE g.singleton
), assessment AS (
 SELECT session_user='postgres' AND current_user='postgres'
 AND row_count=1 AND singleton_count=1 AND exact_gate_inventory AND not_closed_count=0
 AND NOT EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 WHERE state IN ('spent','unknown'))
 AND NOT EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2 WHERE state IN ('spent','unknown'))
 AND (SELECT count(*)=5 AND bool_and(body_state='original_baseline' AND boundary_matches) FROM function_checks)
 AND (SELECT count(*)=4 AND bool_and(constraint_state='original_baseline') FROM constraint_checks)
 AS ready FROM gate_snapshot
)
{final};
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--query-only", action="store_true")
    mode.add_argument("--fixture-check", action="store_true")
    args = parser.parse_args()
    if args.fixture_check:
        # psql-only assertions. Never execute candidate DDL in this script.
        print(query(fixture=True).rstrip().removesuffix(";"))
        print(r"\gset")
        print(r"\if :preflight_fixture_ok")
        print(r"\echo PASS preflight identifies three corrected bodies, two rolled-back legacy definitions and refuses original-baseline readiness")
        print(r"\else")
        print("SELECT 1/0 AS preflight_fixture_assertion_failed;")
        print(r"\endif")
    elif args.query_only:
        print(query(), end="")
    else:
        print("BEGIN TRANSACTION READ ONLY;")
        print("SET LOCAL statement_timeout='15s';")
        print(query(), end="")
        print("COMMIT;")


if __name__ == "__main__":
    main()
