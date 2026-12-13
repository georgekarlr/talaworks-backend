"""Fixed parallel billing review, only on the verified private scratch PG17 socket."""
import argparse
import importlib.util
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT=Path(__file__).resolve().parents[1]
SETUP='tests/sql/fixtures/standard-billing-concurrency-setup.sql'
SETUP_PIN='28778922b1d2fce5c478c4104df5529249b4105c'
REVOCATION='docs/sql/standard-billing-payer-concurrency-candidate.sql'
REVOCATION_PIN='97a8655e2c2a1ae35b49dcca3d38f7acda139722'
BOUNDARY='tests/sql/fixtures/standard-billing-private-boundary-regression.sql'
BOUNDARY_PIN='ca08729283fac6640a2f8b76c5147c7999ea86c4'
DRIVER_SETUP='tests/sql/fixtures/standard-billing-driver-setup.sql'
DRIVER_SETUP_PIN='9265d8ac0f767127df49e25aaa040304c21cad6d'
SESSION_FENCE='tests/sql/fixtures/standard-billing-session-fence-setup.sql'
SESSION_FENCE_PIN='3a119e544bccc1a321161135d48d5ece25f090fa'
STAFF_RECOVERY='tests/sql/fixtures/standard-billing-staff-recovery-setup.sql'
STAFF_RECOVERY_PIN='90b521a4c0f50c3054ea9906286be48b98eacdea'
ELIGIBILITY='tests/sql/fixtures/standard-billing-eligibility-fence-setup.sql'
ELIGIBILITY_PIN='bf88b645c6b1755b5acd4303ca136a3a1f62b04f'
IDENTITY_ELIGIBILITY='tests/sql/fixtures/standard-billing-identity-eligibility-fence-setup.sql'
IDENTITY_ELIGIBILITY_PIN='89dff222aea09bb4ffa5844c2b6cd8177758b369'
ALLOCATION_REVIEW='tests/sql/fixtures/standard-billing-allocation-fence-setup.sql'
ALLOCATION_REVIEW_PIN='58d7a485b8ab1008cb068cf55daed7225a3d9e31'
JOURNAL_REVIEW='tests/sql/fixtures/standard-billing-journal-review-setup.sql'
JOURNAL_REVIEW_PIN='dfabca81166a7b7e4334261ec674525b42a2cc4a'
JOURNAL_ENFORCEMENT='tests/sql/fixtures/standard-billing-journal-enforcement-setup.sql'
JOURNAL_ENFORCEMENT_PIN='b7c48c2435e1e97a57e6949bf8f445e5e62dec1d'
INVOICE_JOURNAL='tests/sql/fixtures/standard-billing-invoice-journal-setup.sql'
INVOICE_JOURNAL_PIN='e05df67fdea22fcc57b504e4c0d6e0b2099deb6d'
CYCLE_CLOSURE='tests/sql/fixtures/standard-billing-cycle-closure-setup.sql'
CYCLE_CLOSURE_PIN='d8e543229266d8c93930d18fc1c79cab14efc693'
SUCCESSOR_CYCLE='tests/sql/fixtures/standard-billing-successor-cycle-setup.sql'
SUCCESSOR_CYCLE_PIN='91371417b7855a4b7c92b20ea8215486e32c3f25'
SUCCESSOR_INVOICE='tests/sql/fixtures/standard-billing-successor-invoice-setup.sql'
SUCCESSOR_INVOICE_PIN='86a4b07397abe8603935e50e05c09ecde20daf4b'
SUCCESSOR_CLOSURE='tests/sql/fixtures/standard-billing-successor-closure-setup.sql'
SUCCESSOR_CLOSURE_PIN='c1b7db0cc87aafe50dddebc5b1a71cac9495a690'
SUCCESSOR_DISCOVERY='tests/sql/fixtures/standard-billing-successor-discovery-setup.sql'
SUCCESSOR_DISCOVERY_PIN='05ad862cf4a15118a9d241e254d7408a41e1db97'
ORG='00000000-0000-4000-8000-000000000011'
ACCOUNT='00000000-0000-4000-8000-000000000031'
CONTRACT='00000000-0000-4000-8000-000000000041'
QUOTE_REQ='00000000-0000-4000-8000-000000000051'
INVOICE_REQ='00000000-0000-4000-8000-000000000052'
STALE_REQ='00000000-0000-4000-8000-000000000053'
CLAIMS='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"00000000-0000-4000-8000-000000000101","role":"authenticated","is_anonymous":false}'
UUID_LINE=re.compile(r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$')

def load_billing():
    spec=importlib.util.spec_from_file_location('billing_foundation',ROOT/'scripts/review-standard-billing-foundation.py')
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

def prepare(billing,managed,review,root=ROOT,*,revocation=False,boundary=False,driver=False,authorization=False,staff_recovery=False,eligibility=False,identity_eligibility=False,allocation_review=False,journal_review=False,journal_enforcement=False,invoice_journal=False,cycle_closure=False,successor_cycle=False,successor_invoice=False,successor_closure=False,successor_discovery=False):
    if successor_discovery:
        successor_closure=True
    if successor_closure:
        successor_invoice=True
    if successor_invoice:
        successor_cycle=True
    if successor_cycle:
        cycle_closure=True
    if cycle_closure:
        invoice_journal=True
    if invoice_journal:
        journal_enforcement=True
    if journal_enforcement:
        journal_review=True
    if journal_review:
        allocation_review=True
    if allocation_review:
        identity_eligibility=True
    if identity_eligibility:
        eligibility=True
    if eligibility:
        staff_recovery=True
    if staff_recovery:
        authorization=True
    if authorization:
        driver=True
    if driver:
        boundary=True
    staged=billing.prepare_billing_checkpoint(managed,review,root,payer=True)
    if revocation or boundary:
        patch=review.read_sql(root,REVOCATION)
        review.require(REVOCATION not in {x[0] for x in staged} and review.blob_sha(patch)==REVOCATION_PIN,'Revocation candidate pin mismatch')
        staged=(*staged,(REVOCATION,patch,(),'postgres'))
    body=review.read_sql(root,SETUP)
    review.require(SETUP not in {x[0] for x in staged} and review.blob_sha(body)==SETUP_PIN,'Concurrency fixture pin mismatch')
    review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Concurrency byte budget exceeded')
    staged=(*staged,(SETUP,body,(),'supabase_admin'))
    if boundary:
        fixture=review.read_sql(root,BOUNDARY)
        review.require(BOUNDARY not in {x[0] for x in staged} and review.blob_sha(fixture)==BOUNDARY_PIN,'Private boundary fixture pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(fixture)<=review.MAX_TOTAL,'Private boundary byte budget exceeded')
        staged=(*staged,(BOUNDARY,fixture,(),'supabase_admin'))
    if driver:
        body=review.read_sql(root,DRIVER_SETUP)
        review.require(DRIVER_SETUP not in {x[0] for x in staged} and review.blob_sha(body)==DRIVER_SETUP_PIN,'Driver setup pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Driver setup byte budget exceeded')
        staged=(*staged,(DRIVER_SETUP,body,(),'supabase_admin'))
    if authorization:
        body=review.read_sql(root,SESSION_FENCE)
        review.require(SESSION_FENCE not in {x[0] for x in staged} and review.blob_sha(body)==SESSION_FENCE_PIN,'Session fence pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Session fence byte budget exceeded')
        staged=(*staged,(SESSION_FENCE,body,(),'supabase_admin'))
    if staff_recovery:
        body=review.read_sql(root,STAFF_RECOVERY)
        review.require(STAFF_RECOVERY not in {x[0] for x in staged} and review.blob_sha(body)==STAFF_RECOVERY_PIN,'Staff recovery pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Staff recovery byte budget exceeded')
        staged=(*staged,(STAFF_RECOVERY,body,(),'supabase_admin'))
    if eligibility:
        body=review.read_sql(root,ELIGIBILITY)
        review.require(ELIGIBILITY not in {x[0] for x in staged} and review.blob_sha(body)==ELIGIBILITY_PIN,'Eligibility fence pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Eligibility fence byte budget exceeded')
        staged=(*staged,(ELIGIBILITY,body,(),'supabase_admin'))
    if identity_eligibility:
        body=review.read_sql(root,IDENTITY_ELIGIBILITY)
        review.require(IDENTITY_ELIGIBILITY not in {x[0] for x in staged} and review.blob_sha(body)==IDENTITY_ELIGIBILITY_PIN,'Identity eligibility pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Identity eligibility byte budget exceeded')
        staged=(*staged,(IDENTITY_ELIGIBILITY,body,(),'supabase_admin'))
    if allocation_review:
        body=review.read_sql(root,ALLOCATION_REVIEW)
        review.require(ALLOCATION_REVIEW not in {x[0] for x in staged} and review.blob_sha(body)==ALLOCATION_REVIEW_PIN,'Allocation review pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Allocation review byte budget exceeded')
        staged=(*staged,(ALLOCATION_REVIEW,body,(),'supabase_admin'))
    if journal_review:
        body=review.read_sql(root,JOURNAL_REVIEW)
        review.require(JOURNAL_REVIEW not in {x[0] for x in staged} and review.blob_sha(body)==JOURNAL_REVIEW_PIN,'Journal review pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Journal review byte budget exceeded')
        staged=(*staged,(JOURNAL_REVIEW,body,(),'supabase_admin'))
    if journal_enforcement:
        body=review.read_sql(root,JOURNAL_ENFORCEMENT)
        review.require(JOURNAL_ENFORCEMENT not in {x[0] for x in staged} and review.blob_sha(body)==JOURNAL_ENFORCEMENT_PIN,'Journal enforcement pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Journal enforcement byte budget exceeded')
        staged=(*staged,(JOURNAL_ENFORCEMENT,body,(),'supabase_admin'))
    if invoice_journal:
        body=review.read_sql(root,INVOICE_JOURNAL)
        review.require(INVOICE_JOURNAL not in {x[0] for x in staged} and review.blob_sha(body)==INVOICE_JOURNAL_PIN,'Invoice journal pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Invoice journal byte budget exceeded')
        staged=(*staged,(INVOICE_JOURNAL,body,(),'supabase_admin'))
    if cycle_closure:
        body=review.read_sql(root,CYCLE_CLOSURE)
        review.require(CYCLE_CLOSURE not in {x[0] for x in staged} and review.blob_sha(body)==CYCLE_CLOSURE_PIN,'Cycle closure pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Cycle closure byte budget exceeded')
        staged=(*staged,(CYCLE_CLOSURE,body,(),'supabase_admin'))
    if successor_cycle:
        body=review.read_sql(root,SUCCESSOR_CYCLE)
        review.require(SUCCESSOR_CYCLE not in {x[0] for x in staged} and review.blob_sha(body)==SUCCESSOR_CYCLE_PIN,'Successor cycle pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Successor cycle byte budget exceeded')
        staged=(*staged,(SUCCESSOR_CYCLE,body,(),'supabase_admin'))
    if successor_invoice:
        body=review.read_sql(root,SUCCESSOR_INVOICE)
        review.require(SUCCESSOR_INVOICE not in {x[0] for x in staged} and review.blob_sha(body)==SUCCESSOR_INVOICE_PIN,'Successor invoice pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Successor invoice byte budget exceeded')
        staged=(*staged,(SUCCESSOR_INVOICE,body,(),'supabase_admin'))
    if successor_closure:
        body=review.read_sql(root,SUCCESSOR_CLOSURE)
        review.require(SUCCESSOR_CLOSURE not in {x[0] for x in staged} and review.blob_sha(body)==SUCCESSOR_CLOSURE_PIN,'Successor closure pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Successor closure byte budget exceeded')
        staged=(*staged,(SUCCESSOR_CLOSURE,body,(),'supabase_admin'))
    if successor_discovery:
        body=review.read_sql(root,SUCCESSOR_DISCOVERY)
        review.require(SUCCESSOR_DISCOVERY not in {x[0] for x in staged} and review.blob_sha(body)==SUCCESSOR_DISCOVERY_PIN,'Successor discovery pin mismatch')
        review.require(sum(len(x[1]) for x in staged)+len(body)<=review.MAX_TOTAL,'Successor discovery byte budget exceeded')
        staged=(*staged,(SUCCESSOR_DISCOVERY,body,(),'supabase_admin'))
    return staged

def begin(name):
    # Names are fixed internal labels, not command parameters from a caller.
    if name not in ('billing-holder','billing-contender','billing-replay','billing-scope-change','billing-stale'):
        raise ValueError('Unknown concurrency session label')
    return ("\\set VERBOSITY verbose\n"
            f"SET application_name='{name}';\n"
            "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"
            "SET LOCAL lock_timeout='10s';\n"
            "SET LOCAL statement_timeout='20s';\n"
            "SET LOCAL idle_in_transaction_session_timeout='30s';\n"
            f"SET LOCAL request.jwt.claims='{CLAIMS}';\n"
            f"SET LOCAL request.jwt.claim='{CLAIMS}';\n")

def quote_sql(req):
    return f"SELECT tw_billing_private.create_review_quote('{ORG}','{ACCOUNT}','{CONTRACT}','{req}',5,1,'annual');\n"

def invoice_sql(quote,request=INVOICE_REQ):
    if not UUID_LINE.fullmatch(quote) or not UUID_LINE.fullmatch(request):
        raise ValueError('Unexpected quote ID')
    return f"SELECT tw_billing_private.confirm_review_invoice('{ORG}','{ACCOUNT}','{quote}','{request}',true);\n"

def read_id(output):
    ids=[s.strip() for s in output.splitlines() if UUID_LINE.fullmatch(s.strip())]
    if len(ids)!=1:
        raise ValueError('Expected exactly one draft ID: '+output[-1500:])
    return ids[0]

def sqlstate(output):
    # Match only a single actual verbose psql ERROR header, not arbitrary
    # text in CONTEXT, a notice, or a second unrelated error.
    codes=re.findall(r'^ERROR:[ \t]+([0-9A-Z]{5}):',output,re.MULTILINE)
    return codes[0] if len(codes)==1 else None

def conflict(output):
    return sqlstate(output) in ('40001','23505')

def failed_with_sqlstate(code,output,*allowed):
    return code!=0 and sqlstate(output) in allowed

def require_result(code,output):
    if code!=0:
        raise ValueError('Unexpected billing session failure: '+output[-2000:])
    return read_id(output)

def send(process,sql):
    process.stdin.write(sql)
    process.stdin.flush()

def finish(process,sql):
    output,_=process.communicate(sql,timeout=25)
    return process.returncode,output

def wait_for(observe,process,sql,description):
    deadline=time.monotonic()+8
    while time.monotonic()<deadline:
        if process.poll() is not None:
            output,_=process.communicate(timeout=2)
            raise ValueError(description+' exited early: '+output[-1800:])
        if observe(sql)=='1':
            return
        time.sleep(.04)
    raise ValueError('Did not observe '+description)

def concurrent_same_request(start,observe,statement,operation):
    if operation not in ('create_review_quote','confirm_review_invoice'):
        raise ValueError('Unknown billing race')
    holder=start()
    send(holder,begin('billing-holder')+statement)
    wait_for(observe,holder,
        "SELECT count(*) FROM pg_stat_activity WHERE application_name='billing-holder' AND state='idle in transaction' AND query LIKE '%"+operation+"%'",
        'holder after draft insert')
    contender=start()
    send(contender,begin('billing-contender')+statement+'COMMIT;\n')
    wait_for(observe,contender,
        "SELECT count(*) FROM pg_stat_activity WHERE application_name='billing-contender' AND wait_event_type='Lock' AND query LIKE '%"+operation+"%'",
        'contender blocked on transaction lock')
    winner=require_result(*finish(holder,'COMMIT;\n\\q\n'))
    code,output=finish(contender,'\\q\n')
    if code==0:
        if read_id(output)!=winner:
            raise ValueError('Concurrent request returned another draft ID')
    elif not conflict(output):
        raise ValueError('Unexpected concurrent failure: '+output[-2000:])
    replay=start()
    if require_result(*finish(replay,begin('billing-replay')+statement+'COMMIT;\n\\q\n'))!=winner:
        raise ValueError('Fresh exact replay did not return committed ID')
    print('PASS: overlapping '+operation+'; observed lock wait, single committed identity and fresh replay',flush=True)
    return winner

def run_races(start,observe):
    quote=concurrent_same_request(start,observe,quote_sql(QUOTE_REQ),'create_review_quote')
    if observe('SELECT count(*) FROM tw_billing_private.quote_drafts')!='1' or observe('SELECT count(*) FROM tw_billing_private.quote_scope_evidence')!='1':
        raise ValueError('Concurrent quote persisted duplicate or missing scope')
    invoice=concurrent_same_request(start,observe,invoice_sql(quote),'confirm_review_invoice')
    if observe("SELECT count(*) FROM tw_billing_private.invoice_drafts WHERE state='review-draft' AND id='"+invoice+"'")!='1' or observe('SELECT count(*) FROM tw_billing_private.invoice_drafts')!='1':
        raise ValueError('Concurrent invoice persisted duplicate or invalid state')
    # Separate fresh-snapshot stale-scope regression, not a proof of concurrent revocation.
    p=start()
    stale=require_result(*finish(p,begin('billing-replay')+quote_sql(STALE_REQ)+'COMMIT;\n\\q\n'))
    p=start()
    code,output=finish(p,begin('billing-scope-change')+
        f"SELECT 1 FROM tw_identity.organizations WHERE id='{ORG}' FOR UPDATE;\n"
        "DELETE FROM tw_identity.group_grants WHERE principal_id='00000000-0000-4000-8000-000000000002';\n"
        f"INSERT INTO tw_identity.group_grants(org_id,group_id,principal_id,preset) VALUES('{ORG}','00000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000003','Viewer');\nCOMMIT;\n\\q\n")
    if code!=0:
        raise ValueError('Synthetic scope change failed: '+output[-2000:])
    p=start()
    code,output=finish(p,begin('billing-stale')+invoice_sql(stale)+'COMMIT;\n\\q\n')
    if code==0 or not re.search(r'ERROR:\s+23514:.*Quote stale or expired',output):
        raise ValueError('Fresh transaction did not reject changed scope: '+output[-2000:])
    if observe('SELECT count(*) FROM tw_billing_private.invoice_drafts')!='1':
        raise ValueError('Stale draft created invoice')
    if observe("SELECT count(*) FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb")!='0' or observe('SELECT count(*) FROM tw_attachment_http_private.registry')!='0':
        raise ValueError('Concurrency review activated workflow')
    print('PASS: committed same-count scope change rejected in fresh transaction; non-payable state preserved',flush=True)

def run_revocation_race(start,observe):
    p=start()
    quote=require_result(*finish(p,begin('billing-replay')+quote_sql('00000000-0000-4000-8000-000000000054')+'COMMIT;\n\\q\n'))
    statement=invoice_sql(quote,'00000000-0000-4000-8000-000000000055')
    holder=start()
    send(holder,begin('billing-holder')+
        f"SELECT 1 FROM tw_identity.organizations WHERE id='{ORG}' FOR UPDATE;\n"
        f"UPDATE tw_identity.memberships SET status='revoked' WHERE org_id='{ORG}' AND principal_id='00000000-0000-4000-8000-000000000001';\n")
    wait_for(observe,holder,
        "SELECT count(*) FROM pg_stat_activity WHERE application_name='billing-holder' AND state='idle in transaction' AND query LIKE '%UPDATE tw_identity.memberships%'",
        'payer revocation before commit')
    contender=start()
    send(contender,begin('billing-contender')+statement+'COMMIT;\n')
    wait_for(observe,contender,
        "SELECT count(*) FROM pg_stat_activity WHERE application_name='billing-contender' AND wait_event_type='Lock' AND query LIKE '%confirm_review_invoice%'",
        'confirmation waiting behind payer revocation')
    code,output=finish(holder,'COMMIT;\n\\q\n')
    if code!=0:
        raise ValueError('Payer revocation failed: '+output[-2000:])
    code,output=finish(contender,'\\q\n')
    if not failed_with_sqlstate(code,output,'40001','42501'):
        raise ValueError('Overlapping confirmation did not fail closed: '+output[-2000:])
    p=start()
    code,output=finish(p,begin('billing-replay')+statement+'COMMIT;\n\\q\n')
    if not failed_with_sqlstate(code,output,'42501'):
        raise ValueError('Fresh revoked payer replay not denied: '+output[-2000:])
    if observe('SELECT count(*) FROM tw_billing_private.invoice_drafts')!='1':
        raise ValueError('Revoked payer created invoice draft')
    print('PASS: overlapping payer revocation first; blocked confirmation denied or serialized, fresh retry denied, no new invoice',flush=True)

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    mode=parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--check',action='store_true')
    mode.add_argument('--run',action='store_true')
    parser.add_argument('--pg-bin',type=Path)
    parser.add_argument('--revocation',action='store_true',help='Include fixed payer membership lock candidate and revocation race')
    parser.add_argument('--boundary',action='store_true',help='Include rollback-only restricted fixture boundary')
    parser.add_argument('--driver',action='store_true',help='Run fixed native pg driver review in a separate scratch cluster')
    parser.add_argument('--authorization',action='store_true',help='Run separate fixed session-fence and reverse revocation driver review')
    parser.add_argument('--staff-recovery',action='store_true',help='Separate disposable staff grant concurrency and read-only recovery review')
    parser.add_argument('--eligibility',action='store_true',help='Separate fixed membership/group eligibility concurrency review')
    parser.add_argument('--identity-eligibility',action='store_true',help='Separate disposable principal and Auth eligibility review')
    parser.add_argument('--allocation-review',action='store_true',help='Separate disposable allocation insertion consistency review')
    parser.add_argument('--journal-review',action='store_true',help='Separate disposable durable reservation journal review')
    parser.add_argument('--journal-enforcement',action='store_true',help='Separate disposable exact reservation enforcement review')
    parser.add_argument('--invoice-journal',action='store_true',help='Separate disposable invoice reservation handoff review')
    parser.add_argument('--cycle-closure',action='store_true',help='Separate disposable completed review closure')
    parser.add_argument('--successor-cycle',action='store_true',help='Separate disposable successor quotation review')
    parser.add_argument('--successor-invoice',action='store_true',help='Separate disposable successor invoice review')
    parser.add_argument('--successor-closure',action='store_true',help='Separate disposable terminal successor closure review')
    parser.add_argument('--successor-discovery',action='store_true',help='Separate disposable successor discovery review')
    args=parser.parse_args()
    billing=load_billing()
    managed=billing.load_managed()
    review=managed.load_runner()
    staged=prepare(billing,managed,review,revocation=args.revocation,boundary=args.boundary,driver=args.driver,authorization=args.authorization,staff_recovery=args.staff_recovery,eligibility=args.eligibility,identity_eligibility=args.identity_eligibility,allocation_review=args.allocation_review,journal_review=args.journal_review,journal_enforcement=args.journal_enforcement,invoice_journal=args.invoice_journal,cycle_closure=args.cycle_closure,successor_cycle=args.successor_cycle,successor_invoice=args.successor_invoice,successor_closure=args.successor_closure,successor_discovery=args.successor_discovery)
    if args.check:
        print(f'PASS: {len(staged)} fixed parallel billing source pins; no database execution.')
        return
    review.require(args.pg_bin is not None,'Provide --pg-bin')
    if args.driver or args.authorization or args.staff_recovery or args.eligibility or args.identity_eligibility or args.allocation_review or args.journal_review or args.journal_enforcement or args.invoice_journal or args.cycle_closure or args.successor_cycle or args.successor_invoice or args.successor_closure or args.successor_discovery:
        with review.disposable_cluster(args.pg_bin,managed_role_probe=True,billing_driver=True,billing_authorization=args.authorization,billing_staff_recovery=args.staff_recovery,billing_eligibility=args.eligibility,billing_identity_eligibility=args.identity_eligibility,billing_allocation_review=args.allocation_review,billing_journal_review=args.journal_review,billing_journal_enforcement=args.journal_enforcement,billing_invoice_journal=args.invoice_journal,billing_cycle_closure=args.cycle_closure,billing_successor_cycle=args.successor_cycle,billing_successor_invoice=args.successor_invoice,billing_successor_closure=args.successor_closure,billing_successor_discovery=args.successor_discovery) as (execute,run_billing_driver):
            managed.apply_staged_checkpoint(review,execute,staged)
            run_billing_driver()
        print('PASS: actual private pg driver integration; scratch cluster destroyed; no release authorization.')
        return
    with review.disposable_cluster(args.pg_bin,managed_role_probe=True,parallel_review=True) as (execute,start,observe):
        managed.apply_staged_checkpoint(review,execute,staged)
        run_races(start,observe)
        if args.revocation or args.boundary:
            run_revocation_race(start,observe)
    print('PASS: private concurrent billing draft review; synthetic cluster destroyed; no release authorization.')

if __name__=='__main__':
    try:
        main()
    except (ValueError,OSError,subprocess.SubprocessError) as exc:
        print(f'Billing concurrency review failed: {exc}',file=sys.stderr)
        sys.exit(1)
