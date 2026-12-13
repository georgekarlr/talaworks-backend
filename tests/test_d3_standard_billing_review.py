import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[1]
SPEC=importlib.util.spec_from_file_location('billing_review',ROOT/'scripts/review-standard-billing-foundation.py')
billing=importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(billing)

class BillingReviewTests(unittest.TestCase):
    def setUp(self):
        self.managed=billing.load_managed()
        self.review=self.managed.load_runner()

    def test_real_source_pins_and_exact_prefix(self):
        prefix=self.managed.prepare_ledger_checkpoint(self.review,ROOT)
        staged=billing.prepare_billing_checkpoint(self.managed,self.review,ROOT)
        self.assertEqual(staged[:75],prefix)
        self.assertEqual(len(staged),77)
        self.assertEqual(tuple((s[0],self.review.blob_sha(s[1]),s[3]) for s in staged[75:]),billing.STEPS)
        self.assertEqual(tuple(s[2] for s in staged[75:]),((),()))

    def test_changed_billing_source_rejected(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==billing.CANDIDATE else b'')):
            with self.assertRaisesRegex(ValueError,'Billing SQL pin mismatch'):
                billing.prepare_billing_checkpoint(self.managed,self.review,ROOT)

    def test_changed_fixture_rejected(self):
        original=self.review.read_sql
        with patch.object(self.review,'read_sql',side_effect=lambda root,name: original(root,name)+(b'\n-- changed' if name==billing.FIXTURE else b'')):
            with self.assertRaisesRegex(ValueError,'Billing SQL pin mismatch'):
                billing.prepare_billing_checkpoint(self.managed,self.review,ROOT)

    def test_combined_byte_budget(self):
        prefix=self.managed.prepare_ledger_checkpoint(self.review,ROOT)
        with patch.object(self.review,'MAX_TOTAL',sum(len(s[1]) for s in prefix)):
            with self.assertRaisesRegex(ValueError,'Billing checkpoint byte budget exceeded'):
                billing.prepare_billing_checkpoint(self.managed,self.review,ROOT)
