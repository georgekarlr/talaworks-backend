"""Verify fixture pinning and placement only; no SQL execution."""
import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('d3_review', ROOT / 'scripts/review-d3-disposable-postgres.py')
review = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(review)


class SyntheticFixturesTest(unittest.TestCase):
    def setUp(self):
        self.paths = [
            'tests/sql/auth-fixture.sql', review.PLATFORM_FIXTURE, 'docs/sql/c2-identity.sql',
            'docs/sql/hosted-machine-foundation-13d10a.sql', review.ROLE_PROBE,
            'docs/sql/hosted-machine-guard-hook-13d10b.sql',
            'docs/sql/hosted-machine-subject-isolation-13d11a.sql', review.TOMBSTONE_FIXTURE,
            'docs/sql/hosted-user-storage-proof-13d16a.sql',
        ]

    def check(self, paths):
        review.validate_fixture_order([(path, b'fixture') for path in paths])

    def test_all_fixture_bytes_match_pins_and_are_self_managed(self):
        self.assertEqual(len(review.FIXTURE_PINS), 3)
        for path, sha in review.FIXTURE_PINS.items():
            data = review.read_sql(ROOT, path)
            self.assertEqual(review.blob_sha(data), sha)
            self.assertEqual(review.transaction_args(path, data), [])
            with self.assertRaisesRegex(ValueError, 'fixture pin mismatch'):
                review.transaction_args(path, data + b' ')

    def test_complete_relative_boundaries(self):
        self.check(self.paths)

    def test_missing_boundary_rejected(self):
        for i in range(len(self.paths)):
            with self.subTest(path=self.paths[i]), self.assertRaisesRegex(ValueError, 'Incomplete synthetic fixture boundaries'):
                self.check(self.paths[:i] + self.paths[i+1:])

    def test_reordered_fixture_rejected(self):
        for i in range(len(self.paths)-1):
            swapped = self.paths[:]
            swapped[i], swapped[i+1] = swapped[i+1], swapped[i]
            with self.subTest(index=i), self.assertRaisesRegex(ValueError, 'Synthetic fixture order mismatch'):
                self.check(swapped)

    def test_existing_manifest_without_fixture_group_unchanged(self):
        self.check(['docs/sql/example.sql'])


if __name__ == '__main__':
    unittest.main()
