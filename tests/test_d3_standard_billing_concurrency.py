import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[1]
SPEC=importlib.util.spec_from_file_location('billing_concurrency',ROOT/'scripts/review-standard-billing-concurrency.py')
module=importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(module)

class BillingConcurrencyReviewTests(unittest.TestCase):
    def setUp(self):
        self.billing=module.load_billing()
        self.managed=self.billing.load_managed()
        self.review=self.managed.load_runner()

    def test_fixed_80_step_prefix(self):
        prefix=self.billing.prepare_billing_checkpoint(self.managed,self.review,ROOT,payer=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT)
        self.assertEqual(staged[:79],prefix)
        self.assertEqual(len(staged),80)
        self.assertEqual(staged[-1][0],module.SETUP)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.SETUP_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_setup_pin_and_combined_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.SETUP else b'')):
            with self.assertRaisesRegex(ValueError,'Concurrency fixture pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT)
        prefix=self.billing.prepare_billing_checkpoint(self.managed,self.review,ROOT,payer=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(s[1]) for s in prefix)):
            with self.assertRaisesRegex(ValueError,'Concurrency byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT)

    def test_conflict_classification_does_not_accept_timeout_or_other_error(self):
        self.assertTrue(module.conflict('ERROR:  40001: could not serialize access'))
        self.assertTrue(module.conflict('ERROR:  23505: duplicate key'))
        for value in ('ERROR:  55P03: lock timeout','ERROR:  42501: denied','ERROR:  23514: stale','40001',''):
            self.assertFalse(module.conflict(value))

    def test_only_exact_single_id_and_known_session_labels(self):
        q='00000000-0000-4000-8000-000000000041'
        self.assertEqual(module.read_id(q+'\n'),q)
        for value in ('',q+'\n'+q,'unexpected'):
            with self.assertRaises(ValueError):
                module.read_id(value)
        with self.assertRaises(ValueError):
            module.invoice_sql("not a uuid")
        with self.assertRaises(ValueError):
            module.begin("not a session")

    def test_revocation_candidate_preserves_original_setup_and_prefix(self):
        baseline=module.prepare(self.billing,self.managed,self.review,ROOT)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,revocation=True)
        self.assertEqual(len(staged),81)
        self.assertEqual(staged[:79],baseline[:79])
        self.assertEqual(staged[-1],baseline[-1])
        self.assertEqual(staged[-2][0],module.REVOCATION)
        self.assertEqual(self.review.blob_sha(staged[-2][1]),module.REVOCATION_PIN)
        self.assertEqual(staged[-2][2:],((),'postgres'))

    def test_changed_revocation_candidate_denied(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.REVOCATION else b'')):
            with self.assertRaisesRegex(ValueError,'Revocation candidate pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,revocation=True)

    def test_revocation_sqlstate_classification_matches_native_error_header(self):
        overlap='ERROR:  40001: could not serialize access due to concurrent update\nCONTEXT:  SQL statement "SELECT 1"\nLOCATION:  ExecLockRows, nodeLockRows.c:226'
        denied='ERROR:  42501: Billing access denied'
        self.assertTrue(module.failed_with_sqlstate(3,overlap,'40001','42501'))
        self.assertTrue(module.failed_with_sqlstate(3,denied,'40001','42501'))
        self.assertTrue(module.failed_with_sqlstate(3,denied,'42501'))
        self.assertFalse(module.failed_with_sqlstate(3,overlap,'42501'))
        self.assertFalse(module.failed_with_sqlstate(0,denied,'42501'))
        for value in ('ERROR:  55P03: lock timeout','ERROR:  23505: duplicate key','ERROR:  23514: stale','NOTICE: ERROR:  42501: misleading','CONTEXT: ERROR:  42501: misleading',r'ERROR:\sss40001: malformed',denied+'\nERROR:  55P03: lock timeout',''):
            with self.subTest(value=value):
                self.assertFalse(module.failed_with_sqlstate(3,value,'40001','42501'))

    def test_private_boundary_preserves_81_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,revocation=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,boundary=True)
        self.assertEqual(staged[:81],prefix)
        self.assertEqual(len(staged),82)
        self.assertEqual(staged[-1][0],module.BOUNDARY)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.BOUNDARY_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_private_boundary_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.BOUNDARY else b'')):
            with self.assertRaisesRegex(ValueError,'Private boundary fixture pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,boundary=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,revocation=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Private boundary byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,boundary=True)

    def test_connected_driver_preserves_82_step_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,boundary=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,driver=True)
        self.assertEqual(staged[:82],prefix)
        self.assertEqual(len(staged),83)
        self.assertEqual(staged[-1][0],module.DRIVER_SETUP)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.DRIVER_SETUP_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_driver_setup_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.DRIVER_SETUP else b'')):
            with self.assertRaisesRegex(ValueError,'Driver setup pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,driver=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,boundary=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Driver setup byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,driver=True)

    def test_authorization_driver_preserves_83_step_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,driver=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,authorization=True)
        self.assertEqual(staged[:83],prefix)
        self.assertEqual(len(staged),84)
        self.assertEqual(staged[-1][0],module.SESSION_FENCE)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.SESSION_FENCE_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_session_fence_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.SESSION_FENCE else b'')):
            with self.assertRaisesRegex(ValueError,'Session fence pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,authorization=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,driver=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Session fence byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,authorization=True)

    def test_staff_recovery_preserves_84_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,authorization=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,staff_recovery=True)
        self.assertEqual(staged[:84],prefix)
        self.assertEqual(len(staged),85)
        self.assertEqual(staged[-1][0],module.STAFF_RECOVERY)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.STAFF_RECOVERY_PIN)

    def test_staff_recovery_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.STAFF_RECOVERY else b'')):
            with self.assertRaisesRegex(ValueError,'Staff recovery pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,staff_recovery=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,authorization=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Staff recovery byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,staff_recovery=True)

    def test_eligibility_preserves_85_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,staff_recovery=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,eligibility=True)
        self.assertEqual(staged[:85],prefix)
        self.assertEqual(len(staged),86)
        self.assertEqual(staged[-1][0],module.ELIGIBILITY)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.ELIGIBILITY_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_eligibility_fence_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.ELIGIBILITY else b'')):
            with self.assertRaisesRegex(ValueError,'Eligibility fence pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,eligibility=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,staff_recovery=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Eligibility fence byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,eligibility=True)

    def test_identity_eligibility_preserves_86_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,eligibility=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,identity_eligibility=True)
        self.assertEqual(staged[:86],prefix)
        self.assertEqual(len(staged),87)
        self.assertEqual(staged[-1][0],module.IDENTITY_ELIGIBILITY)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.IDENTITY_ELIGIBILITY_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_identity_eligibility_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.IDENTITY_ELIGIBILITY else b'')):
            with self.assertRaisesRegex(ValueError,'Identity eligibility pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,identity_eligibility=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,eligibility=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Identity eligibility byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,identity_eligibility=True)

    def test_allocation_review_preserves_87_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,identity_eligibility=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,allocation_review=True)
        self.assertEqual(staged[:87],prefix)
        self.assertEqual(len(staged),88)
        self.assertEqual(staged[-1][0],module.ALLOCATION_REVIEW)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.ALLOCATION_REVIEW_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_allocation_review_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.ALLOCATION_REVIEW else b'')):
            with self.assertRaisesRegex(ValueError,'Allocation review pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,allocation_review=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,identity_eligibility=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Allocation review byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,allocation_review=True)

    def test_journal_review_preserves_88_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,allocation_review=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,journal_review=True)
        self.assertEqual(staged[:88],prefix)
        self.assertEqual(len(staged),89)
        self.assertEqual(staged[-1][0],module.JOURNAL_REVIEW)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.JOURNAL_REVIEW_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_journal_review_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.JOURNAL_REVIEW else b'')):
            with self.assertRaisesRegex(ValueError,'Journal review pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,journal_review=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,allocation_review=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Journal review byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,journal_review=True)

    def test_journal_enforcement_preserves_89_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,journal_review=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,journal_enforcement=True)
        self.assertEqual(staged[:89],prefix)
        self.assertEqual(len(staged),90)
        self.assertEqual(staged[-1][0],module.JOURNAL_ENFORCEMENT)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.JOURNAL_ENFORCEMENT_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_journal_enforcement_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.JOURNAL_ENFORCEMENT else b'')):
            with self.assertRaisesRegex(ValueError,'Journal enforcement pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,journal_enforcement=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,journal_review=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Journal enforcement byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,journal_enforcement=True)

    def test_invoice_journal_preserves_90_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,journal_enforcement=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,invoice_journal=True)
        self.assertEqual(staged[:90],prefix)
        self.assertEqual(len(staged),91)
        self.assertEqual(staged[-1][0],module.INVOICE_JOURNAL)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.INVOICE_JOURNAL_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_invoice_journal_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.INVOICE_JOURNAL else b'')):
            with self.assertRaisesRegex(ValueError,'Invoice journal pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,invoice_journal=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,journal_enforcement=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Invoice journal byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,invoice_journal=True)

    def test_cycle_closure_preserves_91_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,invoice_journal=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,cycle_closure=True)
        self.assertEqual(staged[:91],prefix)
        self.assertEqual(len(staged),92)
        self.assertEqual(staged[-1][0],module.CYCLE_CLOSURE)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.CYCLE_CLOSURE_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_cycle_closure_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.CYCLE_CLOSURE else b'')):
            with self.assertRaisesRegex(ValueError,'Cycle closure pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,cycle_closure=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,invoice_journal=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Cycle closure byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,cycle_closure=True)

    def test_successor_cycle_preserves_92_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,cycle_closure=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,successor_cycle=True)
        self.assertEqual(staged[:92],prefix)
        self.assertEqual(len(staged),93)
        self.assertEqual(staged[-1][0],module.SUCCESSOR_CYCLE)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.SUCCESSOR_CYCLE_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_successor_cycle_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.SUCCESSOR_CYCLE else b'')):
            with self.assertRaisesRegex(ValueError,'Successor cycle pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,successor_cycle=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,cycle_closure=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Successor cycle byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,successor_cycle=True)

    def test_successor_invoice_preserves_93_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,successor_cycle=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,successor_invoice=True)
        self.assertEqual(staged[:93],prefix)
        self.assertEqual(len(staged),94)
        self.assertEqual(staged[-1][0],module.SUCCESSOR_INVOICE)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.SUCCESSOR_INVOICE_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_successor_invoice_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.SUCCESSOR_INVOICE else b'')):
            with self.assertRaisesRegex(ValueError,'Successor invoice pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,successor_invoice=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,successor_cycle=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Successor invoice byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,successor_invoice=True)

    def test_successor_closure_preserves_94_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,successor_invoice=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,successor_closure=True)
        self.assertEqual(staged[:94],prefix)
        self.assertEqual(len(staged),95)
        self.assertEqual(staged[-1][0],module.SUCCESSOR_CLOSURE)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.SUCCESSOR_CLOSURE_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_successor_closure_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.SUCCESSOR_CLOSURE else b'')):
            with self.assertRaisesRegex(ValueError,'Successor closure pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,successor_closure=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,successor_invoice=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Successor closure byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,successor_closure=True)

    def test_successor_discovery_preserves_95_source_prefix(self):
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,successor_closure=True)
        staged=module.prepare(self.billing,self.managed,self.review,ROOT,successor_discovery=True)
        self.assertEqual(staged[:95],prefix)
        self.assertEqual(len(staged),96)
        self.assertEqual(staged[-1][0],module.SUCCESSOR_DISCOVERY)
        self.assertEqual(self.review.blob_sha(staged[-1][1]),module.SUCCESSOR_DISCOVERY_PIN)
        self.assertEqual(staged[-1][2:],((),'supabase_admin'))

    def test_successor_discovery_pin_and_budget(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==module.SUCCESSOR_DISCOVERY else b'')):
            with self.assertRaisesRegex(ValueError,'Successor discovery pin mismatch'):
                module.prepare(self.billing,self.managed,self.review,ROOT,successor_discovery=True)
        prefix=module.prepare(self.billing,self.managed,self.review,ROOT,successor_closure=True)
        with patch.object(self.review,'MAX_TOTAL',sum(len(x[1]) for x in prefix)):
            with self.assertRaisesRegex(ValueError,'Successor discovery byte budget exceeded'):
                module.prepare(self.billing,self.managed,self.review,ROOT,successor_discovery=True)
