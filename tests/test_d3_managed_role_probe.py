"""Command boundary tests for the fixed managed-role experiment; no DB starts."""
import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('d3_review', Path(__file__).resolve().parents[1] / 'scripts/review-d3-disposable-postgres.py')
review = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(review)


class ManagedRoleProbeTest(unittest.TestCase):
    def exercise(self, fail_at=None):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp)
            bin_dir, work = base / 'bin', base / 'scratch'
            bin_dir.mkdir(); work.mkdir()
            for name in ('initdb', 'pg_ctl', 'psql', 'postgres'):
                path = bin_dir / name
                path.touch(); path.chmod(0o700)
            calls, applied = [], []

            def command(argv, **kwargs):
                calls.append(argv)
                name = Path(argv[0]).name
                if name == 'initdb':
                    (work / 'data').mkdir()
                if name == 'pg_ctl' and argv[-1] == 'start':
                    (work / 'data/postmaster.pid').touch()
                if name == 'pg_ctl' and argv[-1] == 'stop':
                    (work / 'data/postmaster.pid').unlink()
                if name == 'psql':
                    self.assertEqual(argv[argv.index('-h')+1], str(work / 'socket'))
                    self.assertIn('ON_ERROR_STOP=1', argv)
                    self.assertNotIn('--single-transaction', argv)
                    if '-Atc' in argv:
                        self.assertEqual(argv[argv.index('-U')+1], 'supabase_admin')
                        return subprocess.CompletedProcess(argv, 0, stdout=str(work / 'data')+'||170006|d3-fixture-v1\n')
                    if '-f' in argv:
                        applied.append((argv[argv.index('-U')+1], Path(argv[-1]).read_bytes()))
                        if len(applied) == fail_at:
                            raise subprocess.CalledProcessError(1, argv)
                return subprocess.CompletedProcess(argv, 0)

            with patch.object(review.os, 'geteuid', return_value=1000), patch.object(review.socket, 'if_nameindex', return_value=[(1, 'lo')]), patch.object(review.tempfile, 'mkdtemp', return_value=str(work)), patch.object(review.subprocess, 'run', side_effect=command):
                if fail_at:
                    with self.assertRaises(subprocess.CalledProcessError):
                        review.run_role_creation_probe(bin_dir)
                else:
                    review.run_role_creation_probe(bin_dir)
            self.assertIn('--username=supabase_admin', calls[0])
            self.assertEqual(applied, [('supabase_admin', review.ROLE_BOOTSTRAP), ('postgres', review.ROLE_CREATION_PROBE)][:fail_at or 2])
            self.assertEqual(calls[-1][-1], 'stop')
            self.assertFalse(work.exists())

    def test_bootstrap_and_creator_use_distinct_real_connections(self):
        self.exercise()

    def test_bootstrap_failure_does_not_start_creator(self):
        self.exercise(fail_at=1)

    def test_creator_failure_stops_and_removes_cluster(self):
        self.exercise(fail_at=2)

    def test_role_probe_rejects_manifest_and_missing_binary_path(self):
        for args in (['review', '--review-role-creation'], ['review', '--review-role-creation', '--pg-bin', '/pg', '--manifest', '/manifest']):
            with patch.object(review.sys, 'argv', args), patch.object(review, 'run_role_creation_probe') as run:
                with self.assertRaisesRegex(ValueError, 'no manifest'):
                    review.main()
                run.assert_not_called()

    def test_role_probe_cannot_be_combined_with_full_runner(self):
        with patch.object(review.sys, 'argv', ['review', '--review-role-creation', '--run']), patch.object(review, 'run_role_creation_probe') as run:
            with self.assertRaises(SystemExit):
                review.main()
            run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
