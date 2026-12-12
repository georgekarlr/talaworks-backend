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
D2_LIFECYCLE_ORDER = (
    'docs/sql/d2-cleanup-worker-candidate.sql',
    'docs/sql/d2-attachment-download-candidate.sql',
    'docs/sql/d2-file-lifecycle-candidate.sql',
)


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
    return tuple(staged)


def run_checkpoint(review, pg_bin, root=ROOT):
    # Validate and snapshot every fixed input before starting a database.
    staged = prepare_checkpoint(review, root)
    with review.disposable_cluster(pg_bin, managed_role_probe=True) as execute:
        execute('Create synthetic non-superuser installer', review.ROLE_BOOTSTRAP)
        for i, (name, body, transaction, role) in enumerate(staged, 1):
            execute(f'[{i}/{len(staged)}] {name}', body, transaction,
                    role='postgres' if role == 'postgres' else None)
    print('PASS: fixed managed foundation through 13D10A and role probe only. Full D3 schema not verified.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--check', action='store_true')
    mode.add_argument('--run', action='store_true')
    parser.add_argument('--pg-bin', type=Path)
    args = parser.parse_args()
    review = load_runner()
    if args.check:
        staged = prepare_checkpoint(review)
        print(f'PASS: {len(staged)} fixed SQL pins and transaction boundaries; no database execution.')
        return
    review.require(args.pg_bin is not None, 'Provide --pg-bin')
    run_checkpoint(review, args.pg_bin)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        print(f'D3 managed foundation checkpoint failed: {exc}', file=sys.stderr)
        sys.exit(1)
