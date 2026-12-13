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

PAYER_STEPS=(
    ('docs/sql/standard-billing-payer-candidate.sql','8376c7a47c2194b7f7b5fb92a34ef6a46043c7a7','postgres'),
    ('tests/sql/fixtures/standard-billing-payer-regression.sql','e0f4cd895d1671911d83d48b2fbaeca54a35d57e','supabase_admin'),
)

def load_managed():
    spec=importlib.util.spec_from_file_location('managed_foundation',ROOT/'scripts/review-d3-managed-foundation.py')
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

def prepare_billing_checkpoint(managed,review,root=ROOT,*,payer=False):
    prefix=managed.prepare_ledger_checkpoint(review,root)
    staged=list(prefix)
    seen={step[0] for step in prefix}
    total=sum(len(step[1]) for step in prefix)
    for name,pin,role in (*STEPS,*PAYER_STEPS) if payer else STEPS:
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
    parser.add_argument('--payer',action='store_true',help='Include fixed private payer and quotation review')
    args=parser.parse_args()
    managed=load_managed()
    review=managed.load_runner()
    staged=prepare_billing_checkpoint(managed,review,payer=args.payer)
    if args.check:
        print(f'PASS: {len(staged)} fixed billing review source pins; no database execution.')
        return
    review.require(args.pg_bin is not None,'Provide --pg-bin')
    managed.execute_staged_checkpoint(review,args.pg_bin,staged)
    if args.payer:
        print('PASS: private payer, sponsored group accounting and non-payable quote confirmation review. No payment, entitlement or release authorization.')
    else:
        print('PASS: private commercial foundation and rollback-only synthetic draft regression. No payment, entitlement or release authorization.')

if __name__=='__main__':
    try:
        main()
    except (ValueError,OSError,subprocess.SubprocessError) as exc:
        print(f'Billing foundation review failed: {exc}',file=sys.stderr)
        sys.exit(1)
