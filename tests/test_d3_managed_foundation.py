"""Checkpoint control-flow tests with a synthetic runner; no database is started."""
from contextlib import contextmanager
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('checkpoint', Path(__file__).resolve().parents[1] / 'scripts/review-d3-managed-foundation.py')
checkpoint = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(checkpoint)


class FixtureRunner:
    MAX_TOTAL = 32 * 1024 * 1024
    ROLE_BOOTSTRAP = b'bootstrap fixture'

    def __init__(self):
        self.started = False
        self.closed = False
        self.calls = []
        self.fail_at = None

    @staticmethod
    def require(ok, message):
        if not ok:
            raise ValueError(message)

    @staticmethod
    def blob_sha(body):
        return hashlib.sha1(f'blob {len(body)}\0'.encode() + body).hexdigest()

    @staticmethod
    def unique_object(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise ValueError('Duplicate key')
        return result

    @staticmethod
    def read_sql(root, name):
        return (root / name).read_bytes()

    @staticmethod
    def transaction_args(name, body):
        return ['--single-transaction'] if name in ('tests/sql/auth-fixture.sql', checkpoint.FOUNDATION) else []

    @contextmanager
    def disposable_cluster(self, pg_bin, *, managed_role_probe=False):
        if not managed_role_probe:
            raise AssertionError('Managed cluster required')
        self.started = True

        def execute(name, body, transaction=(), *, role=None):
            self.calls.append((name, body, tuple(transaction), role))
            if len(self.calls) == self.fail_at:
                raise subprocess.CalledProcessError(1, ['fixture'])

        try:
            yield execute
        finally:
            self.closed = True


class ManagedFoundationTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.runner = FixtureRunner()
        names = ['tests/sql/auth-fixture.sql', checkpoint.PLATFORM, 'docs/sql/c2-identity.sql',
                 *[f'docs/sql/fixture-{i}.sql' for i in range(59)], checkpoint.FOUNDATION, checkpoint.ROLE_PROBE]
        names[13:16] = checkpoint.D2_LIFECYCLE_ORDER
        for i, name in checkpoint.AUTH_ROLE_STEPS.items():
            names[i-1] = name
        self.steps = []
        for i, name in enumerate(names):
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            body = f'-- synthetic {i}\nSELECT 1;\n'.encode()
            path.write_bytes(body)
            self.steps.append({'path': name, 'blobSha': self.runner.blob_sha(body),
                               'role': 'supabase_admin' if i < 2 else 'postgres',
                               'transaction': 'external' if self.runner.transaction_args(name, body) else 'self-managed'})

    def pin_plan(self):
        raw = json.dumps({'format': 'd3-managed-foundation-checkpoint-v1', 'scope': 'disposable-only-prefix-through-13d10a', 'steps': self.steps}).encode()
        (self.root / checkpoint.CHECKPOINT).write_bytes(raw)
        return patch.object(checkpoint, 'CHECKPOINT_SHA', self.runner.blob_sha(raw))

    def seed_extension(self, *, ledger=False):
        self.runner.EXTERNAL_TRANSACTIONS = {}
        names = checkpoint.EXTENDED_STEPS + (checkpoint.LEDGER_STEPS if ledger else ())
        for i, name in enumerate(names):
            body = f'-- synthetic extension {i}\nSELECT 1;\n'.encode()
            target = self.root / name
            target.write_bytes(body)
            self.runner.EXTERNAL_TRANSACTIONS[name] = self.runner.blob_sha(body)
        original = self.runner.transaction_args
        self.runner.transaction_args = lambda name, body: (
            ['--single-transaction'] if name in self.runner.EXTERNAL_TRANSACTIONS
            else original(name, body))

    def test_extension_preserves_prefix_and_fixed_order(self):
        self.seed_extension()
        with self.pin_plan():
            prefix = checkpoint.prepare_checkpoint(self.runner, self.root)
            staged = checkpoint.prepare_extended_checkpoint(self.runner, self.root)
        self.assertEqual(staged[:64], prefix)
        self.assertEqual(len(staged), 70)
        self.assertEqual(tuple(s[0] for s in staged[64:]), checkpoint.EXTENDED_STEPS)
        self.assertTrue(all(s[2:] == (('--single-transaction',), 'postgres') for s in staged[64:]))

    def test_extension_changed_sql_fails_before_cluster(self):
        self.seed_extension()
        (self.root / checkpoint.EXTENDED_STEPS[-1]).write_bytes(b'changed')
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'Extended SQL pin mismatch'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, extended=True)
        self.assertFalse(self.runner.started)

    def test_extension_missing_external_pin_fails_before_cluster(self):
        self.seed_extension()
        del self.runner.EXTERNAL_TRANSACTIONS[checkpoint.EXTENDED_STEPS[0]]
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'Extended SQL pin mismatch'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, extended=True)
        self.assertFalse(self.runner.started)

    def test_extension_transaction_mismatch_fails_before_cluster(self):
        self.seed_extension()
        original = self.runner.transaction_args
        self.runner.transaction_args = lambda name, body: (
            [] if name == checkpoint.EXTENDED_STEPS[-1] else original(name, body))
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'Extended transaction boundary mismatch'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, extended=True)
        self.assertFalse(self.runner.started)

    def test_extension_runs_after_probe_revocation_under_installer(self):
        self.seed_extension()
        with self.pin_plan():
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, extended=True)
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 77)
        self.assertEqual(self.runner.calls[70][1], checkpoint.SETTINGS_TEST_REVOKE)
        self.assertEqual([c[0].split('] ', 1)[1] for c in self.runner.calls[71:]], list(checkpoint.EXTENDED_STEPS))
        self.assertTrue(all(c[2:] == (('--single-transaction',), 'postgres') for c in self.runner.calls[71:]))

    def test_extension_never_runs_when_settings_revocation_fails(self):
        self.seed_extension()
        self.runner.fail_at = 71
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError), patch('builtins.print') as printed:
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, extended=True)
        printed.assert_not_called()
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 71)
        self.assertEqual(self.runner.calls[-1][1], checkpoint.SETTINGS_TEST_REVOKE)

    def test_extension_combined_byte_budget_fails_before_cluster(self):
        self.seed_extension()
        self.runner.MAX_TOTAL = sum((self.root / s['path']).stat().st_size for s in self.steps)
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'Extended checkpoint byte budget exceeded'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, extended=True)
        self.assertFalse(self.runner.started)

    def test_extension_failure_stops_before_next_candidate(self):
        self.seed_extension()
        self.runner.fail_at = 72
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError), patch('builtins.print') as printed:
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, extended=True)
        printed.assert_not_called()
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 72)

    def test_ledger_preserves_extended_prefix_and_fixed_order(self):
        self.seed_extension(ledger=True)
        with self.pin_plan():
            prefix = checkpoint.prepare_extended_checkpoint(self.runner, self.root)
            staged = checkpoint.prepare_ledger_checkpoint(self.runner, self.root)
        self.assertEqual(staged[:70], prefix)
        self.assertEqual(len(staged), 75)
        self.assertEqual(tuple(s[0] for s in staged[70:]), checkpoint.LEDGER_STEPS)
        self.assertTrue(all(s[2:] == (('--single-transaction',), 'postgres') for s in staged[70:]))

    def test_ledger_changed_bytes_rejected_before_cluster(self):
        self.seed_extension(ledger=True)
        (self.root / checkpoint.LEDGER_STEPS[-1]).write_bytes(b'changed')
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'Extended SQL pin mismatch'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, ledger=True)
        self.assertFalse(self.runner.started)

    def test_ledger_missing_pin_rejected_before_cluster(self):
        self.seed_extension(ledger=True)
        del self.runner.EXTERNAL_TRANSACTIONS[checkpoint.LEDGER_STEPS[0]]
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'Extended SQL pin mismatch'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, ledger=True)
        self.assertFalse(self.runner.started)

    def test_ledger_transaction_mismatch_rejected_before_cluster(self):
        self.seed_extension(ledger=True)
        original = self.runner.transaction_args
        self.runner.transaction_args = lambda name, body: (
            [] if name == checkpoint.LEDGER_STEPS[-1] else original(name, body))
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'Extended transaction boundary mismatch'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, ledger=True)
        self.assertFalse(self.runner.started)

    def test_ledger_duplicate_prefix_step_rejected(self):
        self.seed_extension(ledger=True)
        with self.pin_plan(), patch.object(checkpoint, 'LEDGER_STEPS', (checkpoint.EXTENDED_STEPS[-1],)):
            with self.assertRaisesRegex(ValueError, 'Extended SQL pin mismatch'):
                checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, ledger=True)
        self.assertFalse(self.runner.started)

    def test_ledger_combined_budget_rejected(self):
        self.seed_extension(ledger=True)
        with self.pin_plan():
            prefix = checkpoint.prepare_extended_checkpoint(self.runner, self.root)
            self.runner.MAX_TOTAL = sum(len(s[1]) for s in prefix)
            with self.assertRaisesRegex(ValueError, 'Extended checkpoint byte budget exceeded'):
                checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, ledger=True)
        self.assertFalse(self.runner.started)

    def test_ledger_continuation_options_are_mutually_exclusive(self):
        with self.assertRaisesRegex(ValueError, 'Select exactly one continuation'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, extended=True, ledger=True)
        self.assertFalse(self.runner.started)

    def test_ledger_runs_only_after_verified_prefix_as_installer(self):
        self.seed_extension(ledger=True)
        with self.pin_plan():
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, ledger=True)
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 82)
        self.assertEqual(self.runner.calls[70][1], checkpoint.SETTINGS_TEST_REVOKE)
        self.assertEqual([c[0].split('] ', 1)[1] for c in self.runner.calls[77:]], list(checkpoint.LEDGER_STEPS))
        self.assertTrue(all(c[2:] == (('--single-transaction',), 'postgres') for c in self.runner.calls[77:]))

    def test_ledger_failure_stops_before_following_candidate(self):
        self.seed_extension(ledger=True)
        self.runner.fail_at = 79
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError), patch('builtins.print') as printed:
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root, ledger=True)
        printed.assert_not_called()
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 79)

    def test_fixed_staging_snapshots_bytes_and_role_boundaries(self):
        with self.pin_plan():
            staged = checkpoint.prepare_checkpoint(self.runner, self.root)
        (self.root / self.steps[0]['path']).write_bytes(b'changed')
        self.assertEqual(len(staged), 64)
        self.assertEqual(staged[0][1], b'-- synthetic 0\nSELECT 1;\n')
        self.assertEqual([s[3] for s in staged[:3]], ['supabase_admin', 'supabase_admin', 'postgres'])
        self.assertEqual(staged[-2][2], ('--single-transaction',))
        self.assertEqual(staged[-1][2], ())

    def test_changed_plan_fails_before_cluster(self):
        with self.pin_plan():
            path = self.root / checkpoint.CHECKPOINT
            path.write_bytes(path.read_bytes() + b' ')
            with self.assertRaisesRegex(ValueError, 'source pin mismatch'):
                checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertFalse(self.runner.started)

    def test_changed_sql_fails_before_cluster(self):
        with self.pin_plan():
            (self.root / self.steps[30]['path']).write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'SQL pin mismatch'):
                checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertFalse(self.runner.started)

    def test_role_escalation_rejected_even_with_new_plan_pin(self):
        self.steps[3]['role'] = 'supabase_admin'
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'checkpoint role'):
            checkpoint.prepare_checkpoint(self.runner, self.root)

    def test_transaction_mismatch_rejected(self):
        self.steps[-2]['transaction'] = 'self-managed'
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'transaction boundary'):
            checkpoint.prepare_checkpoint(self.runner, self.root)

    def test_unexpected_endpoint_rejected(self):
        self.steps[-2], self.steps[-1] = self.steps[-1], self.steps[-2]
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'checkpoint endpoints'):
            checkpoint.prepare_checkpoint(self.runner, self.root)

    def test_lifecycle_dependency_order_rejected_even_with_new_plan_pin(self):
        self.steps[13:16] = [self.steps[15], self.steps[13], self.steps[14]]
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'D2 lifecycle dependency order mismatch'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertFalse(self.runner.started)

    def test_auth_test_scope_rejected_even_with_new_plan_pin(self):
        self.steps[28], self.steps[29] = self.steps[29], self.steps[28]
        with self.pin_plan(), self.assertRaisesRegex(ValueError, 'Authenticated test scope mismatch'):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertFalse(self.runner.started)

    def test_execute_uses_bootstrap_only_for_fixture_and_fixed_test_brackets(self):
        with self.pin_plan():
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertTrue(self.runner.closed)
        calls = self.runner.calls
        self.assertEqual(len(calls), 71)
        self.assertEqual(calls[0][1], self.runner.ROLE_BOOTSTRAP)
        self.assertEqual([c[3] for c in calls[:4]], [None, None, None, 'postgres'])
        self.assertEqual([i for i, c in enumerate(calls[3:], 3) if c[3] is None], [29, 31, 39, 41, 68, 70])
        for i in (29, 39):
            self.assertEqual(calls[i][1], checkpoint.AUTH_TEST_GRANT)
            self.assertEqual(calls[i+1][3], 'postgres')
            self.assertEqual(calls[i+2][1], checkpoint.AUTH_TEST_REVOKE)
        self.assertEqual(calls[68][1], checkpoint.SETTINGS_TEST_GRANT)
        self.assertTrue(calls[69][0].endswith(checkpoint.ROLE_PROBE))
        self.assertEqual(calls[69][3], 'postgres')
        self.assertEqual(calls[70][1], checkpoint.SETTINGS_TEST_REVOKE)

    def test_scoped_sql_failure_revokes_then_stops(self):
        self.runner.fail_at = 31
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 32)
        self.assertEqual(self.runner.calls[-1][1], checkpoint.AUTH_TEST_REVOKE)

    def test_grant_failure_stops_without_running_candidate(self):
        self.runner.fail_at = 30
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 30)
        self.assertEqual(self.runner.calls[-1][1], checkpoint.AUTH_TEST_GRANT)

    def test_revoke_failure_stops_before_next_candidate(self):
        self.runner.fail_at = 32
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 32)
        self.assertEqual(self.runner.calls[-1][1], checkpoint.AUTH_TEST_REVOKE)

    def test_settings_bracket_only_for_final_fixed_probe(self):
        self.assertIsNone(checkpoint.permission_bracket(63, checkpoint.ROLE_PROBE))
        self.assertIsNone(checkpoint.permission_bracket(64, checkpoint.FOUNDATION))
        bracket = checkpoint.permission_bracket(64, checkpoint.ROLE_PROBE)
        self.assertEqual(bracket[1], checkpoint.SETTINGS_TEST_GRANT)
        self.assertEqual(bracket[3], checkpoint.SETTINGS_TEST_REVOKE)
        self.assertIn(b'WITH ADMIN FALSE, INHERIT TRUE, SET FALSE', bracket[1])
        self.assertIn(b'GRANTED BY supabase_admin RESTRICT', bracket[3])
        self.assertIn(checkpoint.SETTINGS_TEST_ABSENT, bracket[3])

    def test_settings_grant_failure_never_runs_probe(self):
        self.runner.fail_at = 69
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 69)
        self.assertEqual(self.runner.calls[-1][1], checkpoint.SETTINGS_TEST_GRANT)

    def test_settings_probe_failure_revokes_then_stops(self):
        self.runner.fail_at = 70
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 71)
        self.assertEqual(self.runner.calls[-1][1], checkpoint.SETTINGS_TEST_REVOKE)

    def test_settings_revoke_failure_cannot_report_pass(self):
        self.runner.fail_at = 71
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError), patch('builtins.print') as printed:
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        printed.assert_not_called()
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 71)
        self.assertEqual(self.runner.calls[-1][1], checkpoint.SETTINGS_TEST_REVOKE)

    def test_sql_failure_stops_at_first_failure(self):
        self.runner.fail_at = 5
        with self.pin_plan(), self.assertRaises(subprocess.CalledProcessError):
            checkpoint.run_checkpoint(self.runner, Path('/pg'), self.root)
        self.assertTrue(self.runner.closed)
        self.assertEqual(len(self.runner.calls), 5)


if __name__ == '__main__':
    unittest.main()
