#!/usr/bin/env python3
"""Fixed, disposable managed-role foundation checkpoint; not a full manifest runner."""
import argparse
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
CHECKPOINT = 'docs/d3-managed-foundation-checkpoint.json'
CHECKPOINT_SHA = '55f4e46cada82db4f2fc9aba1ff5ba0138da2157'
PLATFORM = 'tests/sql/fixtures/d3-managed-platform-checkpoint.sql'
FOUNDATION = 'docs/sql/hosted-machine-foundation-13d10a.sql'
ROLE_PROBE = 'tests/sql/fixtures/d3-hosted-role-baseline-probe.sql'
# Fixed next checkpoint: only historical B-G, with original external transaction pins.
EXTENDED_STEPS = (
    'docs/sql/hosted-machine-guard-hook-13d10b.sql',
    'docs/sql/hosted-machine-issuer-13d10c.sql',
    'docs/sql/hosted-machine-session-boundary-13d10d.sql',
    'docs/sql/hosted-machine-operation-bindings-13d10e.sql',
    'docs/sql/hosted-machine-domain-rpcs-13d10f.sql',
    'docs/sql/hosted-canonical-ledger-13d10g.sql',
)
# Fixed sequential canonical ledger continuation; never a caller-supplied manifest.
LEDGER_STEPS = (
    'docs/sql/hosted-canonical-operations-13d10h.sql',
    'docs/sql/hosted-canonical-publication-13d10i.sql',
    'docs/sql/hosted-canonical-legacy-retirement-13d10j.sql',
    'docs/sql/hosted-canonical-retention-inspection-13d10k.sql',
    'docs/sql/hosted-canonical-lifecycle-13d10l.sql',
)
D2_LIFECYCLE_ORDER = (
    'docs/sql/d2-cleanup-worker-candidate.sql',
    'docs/sql/d2-attachment-download-candidate.sql',
    'docs/sql/d2-file-lifecycle-candidate.sql',
)


# The two archived migrations exercise closed RPCs as authenticated.
# Grant only SET, only in the scratch cluster and only around those files.
AUTH_ROLE_STEPS = {
    29: 'docs/sql/d2-submitted-attachment-page-api-candidate.sql',
    37: 'docs/sql/d2-draft-attachment-page-candidate.sql',
}
AUTH_TEST_CONTEXT = b"""BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$ BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin' OR current_database()<>'postgres'
 OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR current_setting('listen_addresses')<>''
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='postgres' AND rolcreaterole AND NOT (rolsuper OR rolinherit OR rolbypassrls))
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated' AND NOT (rolcanlogin OR rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls))
 OR EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.member WHERE r.rolname='authenticated')
 OR EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Closed synthetic authenticated test context required';END IF;
END $guard$;
"""
AUTH_TEST_MEMBERSHIP = b"""DO $membership$ BEGIN
 IF (SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid WHERE r.rolname='authenticated')<>1
 OR NOT EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid JOIN pg_roles u ON u.oid=m.member JOIN pg_roles g ON g.oid=m.grantor
 WHERE r.rolname='authenticated' AND u.rolname='postgres' AND g.rolname='supabase_admin' AND NOT m.admin_option AND NOT m.inherit_option AND m.set_option)
 OR NOT pg_has_role('postgres','authenticated','SET') OR pg_has_role('postgres','authenticated','USAGE')
 THEN RAISE EXCEPTION 'Unexpected synthetic authenticated test membership';END IF;
END $membership$;
"""
AUTH_TEST_ABSENT = b"""DO $absent$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid WHERE r.rolname='authenticated')
 OR pg_has_role('postgres','authenticated','MEMBER')
 THEN RAISE EXCEPTION 'Synthetic authenticated test membership must be absent';END IF;
END $absent$;
"""
AUTH_TEST_GRANT = AUTH_TEST_CONTEXT + AUTH_TEST_ABSENT + b"""GRANT authenticated TO postgres WITH ADMIN FALSE, INHERIT FALSE, SET TRUE GRANTED BY supabase_admin;
""" + AUTH_TEST_MEMBERSHIP + b"COMMIT;\n"
AUTH_TEST_REVOKE = AUTH_TEST_CONTEXT + AUTH_TEST_MEMBERSHIP + b"""REVOKE authenticated FROM postgres GRANTED BY supabase_admin RESTRICT;
""" + AUTH_TEST_ABSENT + b"COMMIT;\n"


# The final read-only probe examines a superuser-restricted GUC. Permit
# inherited settings reads only for that probe, never during migrations.
SETTINGS_TEST_CONTEXT = AUTH_TEST_CONTEXT + AUTH_TEST_ABSENT + b"""DO $closed$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='pg_read_all_settings' AND NOT (rolcanlogin OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 THEN RAISE EXCEPTION 'Closed synthetic settings review required';END IF;
END $closed$;
"""
SETTINGS_TEST_ABSENT = b"""DO $absent$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid JOIN pg_roles u ON u.oid=m.member
 WHERE r.rolname='pg_read_all_settings' AND u.rolname='postgres')
 OR pg_has_role('postgres','pg_read_all_settings','MEMBER')
 OR pg_has_role('postgres','pg_read_all_settings','USAGE')
 OR pg_has_role('postgres','pg_read_all_settings','SET')
 THEN RAISE EXCEPTION 'Synthetic settings test membership must be absent';END IF;
END $absent$;
"""
SETTINGS_TEST_MEMBERSHIP = b"""DO $membership$ BEGIN
 IF (SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid JOIN pg_roles u ON u.oid=m.member WHERE r.rolname='pg_read_all_settings' AND u.rolname='postgres')<>1
 OR NOT EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid JOIN pg_roles u ON u.oid=m.member JOIN pg_roles g ON g.oid=m.grantor
 WHERE r.rolname='pg_read_all_settings' AND u.rolname='postgres' AND g.rolname='supabase_admin' AND NOT m.admin_option AND m.inherit_option AND NOT m.set_option)
 OR NOT pg_has_role('postgres','pg_read_all_settings','USAGE') OR pg_has_role('postgres','pg_read_all_settings','SET')
 THEN RAISE EXCEPTION 'Unexpected synthetic settings test membership';END IF;
END $membership$;
"""
SETTINGS_TEST_GRANT = SETTINGS_TEST_CONTEXT + SETTINGS_TEST_ABSENT + b"""GRANT pg_read_all_settings TO postgres WITH ADMIN FALSE, INHERIT TRUE, SET FALSE GRANTED BY supabase_admin;
""" + SETTINGS_TEST_MEMBERSHIP + b"COMMIT;\n"
SETTINGS_TEST_REVOKE = SETTINGS_TEST_CONTEXT + SETTINGS_TEST_MEMBERSHIP + b"""REVOKE pg_read_all_settings FROM postgres GRANTED BY supabase_admin RESTRICT;
""" + SETTINGS_TEST_ABSENT + b"COMMIT;\n"


def permission_bracket(i, name):
    if AUTH_ROLE_STEPS.get(i) == name:
        return ('Grant synthetic authenticated SET only', AUTH_TEST_GRANT,
                'Revoke synthetic authenticated SET and verify absence', AUTH_TEST_REVOKE)
    if i == 64 and name == ROLE_PROBE:
        return ('Grant synthetic settings read only', SETTINGS_TEST_GRANT,
                'Revoke synthetic settings read and verify absence', SETTINGS_TEST_REVOKE)
    return None


def load_runner():
    spec = importlib.util.spec_from_file_location('d3_disposable_review', ROOT / 'scripts/review-d3-disposable-postgres.py')
    review = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(review)
    return review


def prepare_checkpoint(review, root=ROOT):
    path = root / CHECKPOINT
    review.require(not path.is_symlink() and path.is_file() and path.stat().st_size <= 65536, 'Fixed checkpoint missing or oversized')
    raw = path.read_bytes()
    review.require(review.blob_sha(raw) == CHECKPOINT_SHA, 'Fixed checkpoint source pin mismatch')
    plan = json.loads(raw, object_pairs_hook=review.unique_object)
    review.require(isinstance(plan, dict) and set(plan) == {'format', 'scope', 'steps'}
                   and plan['format'] == 'd3-managed-foundation-checkpoint-v1'
                   and plan['scope'] == 'disposable-only-prefix-through-13d10a', 'Unexpected checkpoint format')
    steps = plan['steps']
    review.require(isinstance(steps, list) and len(steps) == 64, 'Unexpected fixed checkpoint length')
    staged, seen, total = [], set(), 0
    for i, step in enumerate(steps):
        review.require(isinstance(step, dict) and set(step) == {'path', 'blobSha', 'transaction', 'role'}, 'Unexpected checkpoint step')
        name, role = step['path'], step['role']
        review.require(isinstance(name, str) and name not in seen, 'Duplicate checkpoint path')
        review.require(role == ('supabase_admin' if i < 2 else 'postgres'), 'Unexpected checkpoint role')
        body = review.read_sql(root, name)
        review.require(review.blob_sha(body) == step['blobSha'], 'Checkpoint SQL pin mismatch: ' + name)
        args = tuple(review.transaction_args(name, body))
        review.require((step['transaction'], args) in (('external', ('--single-transaction',)), ('self-managed', ())), 'Unexpected transaction boundary: ' + name)
        total += len(body)
        review.require(total <= review.MAX_TOTAL, 'Checkpoint byte budget exceeded')
        seen.add(name)
        staged.append((name, body, args, role))
    names = tuple(s[0] for s in staged)
    review.require(names[:3] == ('tests/sql/auth-fixture.sql', PLATFORM, 'docs/sql/c2-identity.sql')
                   and names[-2:] == (FOUNDATION, ROLE_PROBE), 'Unexpected checkpoint endpoints')
    review.require(names[13:16] == D2_LIFECYCLE_ORDER, 'D2 lifecycle dependency order mismatch')
    review.require(all(names[i-1] == name for i, name in AUTH_ROLE_STEPS.items()), 'Authenticated test scope mismatch')
    return tuple(staged)


def append_fixed_steps(review, root, prefix, steps):
    staged = list(prefix)
    seen = {step[0] for step in prefix}
    total = sum(len(step[1]) for step in prefix)
    for name in steps:
        body = review.read_sql(root, name)
        review.require(name not in seen and name in review.EXTERNAL_TRANSACTIONS
                       and review.blob_sha(body) == review.EXTERNAL_TRANSACTIONS[name],
                       'Extended SQL pin mismatch: ' + name)
        args = tuple(review.transaction_args(name, body))
        review.require(args == ('--single-transaction',), 'Extended transaction boundary mismatch: ' + name)
        total += len(body)
        review.require(total <= review.MAX_TOTAL, 'Extended checkpoint byte budget exceeded')
        staged.append((name, body, args, 'postgres'))
        seen.add(name)
    return tuple(staged)


def prepare_extended_checkpoint(review, root=ROOT):
    return append_fixed_steps(review, root, prepare_checkpoint(review, root), EXTENDED_STEPS)


def prepare_ledger_checkpoint(review, root=ROOT):
    return append_fixed_steps(review, root, prepare_extended_checkpoint(review, root), LEDGER_STEPS)


def prepare_selected_checkpoint(review, root=ROOT, *, extended=False, ledger=False):
    review.require(not (extended and ledger), 'Select exactly one continuation')
    if ledger:
        return prepare_ledger_checkpoint(review, root)
    return prepare_extended_checkpoint(review, root) if extended else prepare_checkpoint(review, root)


def run_checkpoint(review, pg_bin, root=ROOT, *, extended=False, ledger=False):
    # Validate and snapshot every fixed input before starting a database.
    staged = prepare_selected_checkpoint(review, root, extended=extended, ledger=ledger)
    execute_staged_checkpoint(review, pg_bin, staged)
    if ledger:
        print('PASS: fixed managed ledger installation through 13D10L. Inactive schema only; operational ledger and full D3 not verified.')
    elif extended:
        print('PASS: fixed managed extension through 13D10G. Empty ledger foundation only; full D3 schema not verified.')
    else:
        print('PASS: fixed managed foundation through 13D10A and role probe only. Full D3 schema not verified.')


def execute_staged_checkpoint(review, pg_bin, staged):
    with review.disposable_cluster(pg_bin, managed_role_probe=True) as execute:
        apply_staged_checkpoint(review, execute, staged)


def apply_staged_checkpoint(review, execute, staged):
    execute('Create synthetic non-superuser installer', review.ROLE_BOOTSTRAP)
    for i, (name, body, transaction, role) in enumerate(staged, 1):
        bracket = permission_bracket(i, name)
        if bracket is not None:
            execute(f'[{i}/{len(staged)}] {bracket[0]}', bracket[1])
        try:
            execute(f'[{i}/{len(staged)}] {name}', body, transaction,
                    role='postgres' if role == 'postgres' else None)
        finally:
            if bracket is not None:
                execute(f'[{i}/{len(staged)}] {bracket[2]}', bracket[3])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--check', action='store_true')
    mode.add_argument('--run', action='store_true')
    parser.add_argument('--pg-bin', type=Path)
    continuation = parser.add_mutually_exclusive_group()
    continuation.add_argument('--extended', action='store_true', help='Also review fixed 13D10B-G after the original checkpoint')
    continuation.add_argument('--ledger', action='store_true', help='Review fixed 13D10B-L after the original checkpoint')
    args = parser.parse_args()
    review = load_runner()
    if args.check:
        staged = prepare_selected_checkpoint(review, extended=args.extended, ledger=args.ledger)
        print(f'PASS: {len(staged)} fixed SQL pins and transaction boundaries; no database execution.')
        return
    review.require(args.pg_bin is not None, 'Provide --pg-bin')
    run_checkpoint(review, args.pg_bin, extended=args.extended, ledger=args.ledger)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        print(f'D3 managed foundation checkpoint failed: {exc}', file=sys.stderr)
        sys.exit(1)
