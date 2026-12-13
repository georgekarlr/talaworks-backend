"""Fixed disposable commercial foundation review; no production connection."""
import argparse
import importlib.util
from pathlib import Path
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
CANDIDATE='docs/sql/standard-billing-foundation-candidate.sql'
FIXTURE='tests/sql/fixtures/standard-billing-foundation-regression.sql'
STEPS=(
    (CANDIDATE,'0e8547b975a521aca8724c42cfd27e419c072f10','postgres'),
    (FIXTURE,'ad410848d243f20cc81971fd5dca281b1c900320','supabase_admin'),
)

def load_managed():
    spec=importlib.util.spec_from_file_location('managed_foundation',ROOT/'scripts/review-d3-managed-foundation.py')
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

def prepare_billing_checkpoint(managed,review,root=ROOT):
    prefix=managed.prepare_ledger_checkpoint(review,root)
    staged=list(prefix)
    seen={step[0] for step in prefix}
    total=sum(len(step[1]) for step in prefix)
    for name,pin,role in STEPS:
        body=review.read_sql(root,name)
        review.require(name not in seen and review.blob_sha(body)==pin,'Billing SQL pin mismatch: '+name)
        total+=len(body)
        review.require(total<=review.MAX_TOTAL,'Billing checkpoint byte budget exceeded')
        # Both exact pinned sources own their transaction boundaries.
        staged.append((name,body,(),role))
        seen.add(name)
    return tuple(staged)

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    mode=parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--check',action='store_true')
    mode.add_argument('--run',action='store_true')
    parser.add_argument('--pg-bin',type=Path)
    args=parser.parse_args()
    managed=load_managed()
    review=managed.load_runner()
    staged=prepare_billing_checkpoint(managed,review)
    if args.check:
        print(f'PASS: {len(staged)} fixed billing review source pins; no database execution.')
        return
    review.require(args.pg_bin is not None,'Provide --pg-bin')
    managed.execute_staged_checkpoint(review,args.pg_bin,staged)
    print('PASS: private commercial foundation and rollback-only synthetic draft regression. No payment, entitlement or release authorization.')

if __name__=='__main__':
    try:
        main()
    except (ValueError,OSError,subprocess.SubprocessError) as exc:
        print(f'Billing foundation review failed: {exc}',file=sys.stderr)
        sys.exit(1)
