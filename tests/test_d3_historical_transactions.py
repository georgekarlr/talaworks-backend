"""Historical transaction classification tests; no database is started."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('d3_review', Path(__file__).resolve().parents[1] / 'scripts/review-d3-disposable-postgres.py')
review = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(review)


class HistoricalTransactionsTest(unittest.TestCase):
    def test_pinned_external_requires_exact_bytes(self):
        name = 'docs/sql/hosted-canonical-ledger-13d10g.sql'
        body = b'SET LOCAL lock_timeout=\'5s\';\nSELECT 1;\n'
        with patch.dict(review.EXTERNAL_TRANSACTIONS, {name: review.blob_sha(body)}):
            self.assertEqual(review.transaction_args(name, body), ['--single-transaction'])
            with self.assertRaisesRegex(ValueError, 'pin mismatch'):
                review.transaction_args(name, body + b' ')

    def test_self_managed_is_not_wrapped(self):
        self.assertEqual(review.transaction_args('docs/sql/closed.sql', b'BEGIN;\nSET LOCAL lock_timeout=\'5s\';\nCOMMIT;'), [])
        self.assertEqual(review.transaction_args(review.PROBE, b'BEGIN;\nROLLBACK;'), [])

    def test_unreviewed_external_boundary(self):
        with self.assertRaisesRegex(ValueError, 'Unreviewed external'):
            review.transaction_args('docs/sql/new.sql', b'-- fixture\n\nset local lock_timeout=\'1s\';')

    def test_incompatible_baseline_even_if_manifest_pins_it(self):
        with self.assertRaisesRegex(ValueError, '38-table'):
            review.transaction_args(review.INCOMPATIBLE_BASELINE, b'SELECT 1;')

    def test_auth_fixture_exact_path_and_pinned_bytes(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            p = root / 'tests/sql/auth-fixture.sql'
            p.parent.mkdir(parents=True)
            body = b'SELECT 1;'
            p.write_bytes(body)
            self.assertEqual(review.read_sql(root, 'tests/sql/auth-fixture.sql'), body)
            with self.assertRaisesRegex(ValueError, 'pin mismatch'):
                review.transaction_args('tests/sql/auth-fixture.sql', body)
            with self.assertRaisesRegex(ValueError, 'Invalid SQL path'):
                review.read_sql(root, 'tests/sql/other.sql')

    def test_non_executable_inventory_is_not_a_manifest(self):
        raw = json.dumps({'format': 'd3-dependency-inventory-v1', 'executable': False, 'groups': []}).encode()
        with self.assertRaisesRegex(ValueError, 'Invalid manifest'):
            review.verify_manifest(Path('/unused'), raw)

    def test_recovered_foundation_pins_reject_replacement_bytes(self):
        expected = {
            'docs/sql/hosted-machine-foundation-13d10a.sql': '9932ef5b2338eae21e94fe3336aec488f032bd5e',
            'docs/sql/hosted-machine-guard-hook-13d10b.sql': '9901b196e19ee8575bdaf3a7a37df28394c6e366',
            'docs/sql/hosted-machine-issuer-13d10c.sql': 'ef7faa6e46da09bd344a13d37393c54698cb7edd',
            'docs/sql/hosted-machine-session-boundary-13d10d.sql': 'defe802387271b4af523e2a6fb8da838c3f36a47',
            'docs/sql/hosted-machine-operation-bindings-13d10e.sql': '9a4327a27e03cd3143d1418b25f94e128e3e40b7',
            'docs/sql/hosted-machine-domain-rpcs-13d10f.sql': '6d179825aec7ea80581e948772a2473e046e9c45',
            'docs/sql/hosted-machine-subject-isolation-13d11a.sql': '5c2ac5d7e02caee3cb39d6ccf043a61b205d78d0',
        }
        self.assertEqual({p: review.EXTERNAL_TRANSACTIONS[p] for p in expected}, expected)
        for path in expected:
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, 'pin mismatch'):
                review.transaction_args(path, b'SELECT 1;')

    def test_alternative_consolidated_ledger_refused(self):
        with self.assertRaisesRegex(ValueError, 'alternative to the sequential ledger'):
            review.transaction_args(review.INCOMPATIBLE_CONSOLIDATED_LEDGER, b'SELECT 1;')

    def test_known_external_wrapping_inventory(self):
        self.assertEqual(len(review.EXTERNAL_TRANSACTIONS), 22)
        self.assertTrue(all(len(v) == 40 for v in review.EXTERNAL_TRANSACTIONS.values()))
        self.assertFalse(set(review.EXTERNAL_TRANSACTIONS) & {p for p, _ in review.TAIL})


if __name__ == '__main__':
    unittest.main()
