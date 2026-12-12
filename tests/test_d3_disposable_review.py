"""Standard-library harness tests; no PostgreSQL binary or network needed."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('d3_review', Path(__file__).resolve().parents[1] / 'scripts/review-d3-disposable-postgres.py')
review = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(review)


class ManifestTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.files = [self.file(n) for n in ('base', 'tail1', 'tail2')]
        self.tail = tuple((x['path'], x['blobSha']) for x in self.files[1:])

    def file(self, name):
        path = 'docs/sql/' + name + '.sql'
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        data = ('-- ' + name + '\nSELECT 1;\n').encode()
        target.write_bytes(data)
        return {'path': path, 'blobSha': review.blob_sha(data)}

    def verify(self, steps=None, **patches):
        return review.verify_manifest(self.root, json.dumps({'version': 1, 'steps': self.files if steps is None else steps, **patches}).encode(), self.tail)

    def test_verified_bytes_are_not_reread(self):
        staged = self.verify()
        (self.root / self.files[0]['path']).write_text('changed')
        self.assertIn(b'SELECT 1', staged[0][1])
        self.assertIsInstance(staged, tuple)
        self.assertIsInstance(staged[0][1], bytes)

    def test_requires_historical_prefix(self):
        with self.assertRaises(ValueError):
            self.verify(self.files[1:])

    def test_requires_exact_tail_order(self):
        for steps in ([self.files[0], *reversed(self.files[1:])], [*self.files, self.file('extra')], self.files[:-1]):
            with self.subTest(steps=steps), self.assertRaises(ValueError):
                self.verify(steps)

    def test_blob_mismatch(self):
        (self.root / self.files[0]['path']).write_text('changed')
        with self.assertRaisesRegex(ValueError, 'blob mismatch'):
            self.verify()

    def test_duplicate_path(self):
        with self.assertRaisesRegex(ValueError, 'Duplicate SQL path'):
            self.verify([self.files[0], *self.files])

    def test_traversal_and_non_sql_paths(self):
        for path in ('../secret.sql', '/tmp/a.sql', 'docs/sql/../a.sql', 'docs/sql/a.txt', 'docs/sql//a.sql'):
            with self.subTest(path=path), self.assertRaises(ValueError):
                self.verify([{**self.files[0], 'path': path}, *self.files[1:]])

    def test_symlink_refused(self):
        p = self.root / self.files[0]['path']
        p.unlink()
        p.symlink_to(self.root / self.files[1]['path'])
        with self.assertRaisesRegex(ValueError, 'symlink'):
            self.verify()

    def test_exact_manifest_and_step_schema(self):
        for fields in ({'version': True}, {'version': 2}, {'extra': True}):
            with self.assertRaises(ValueError):
                self.verify(**fields)
        with self.assertRaises(ValueError):
            self.verify([{**self.files[0], 'extra': True}, *self.files[1:]])
        with self.assertRaisesRegex(ValueError, 'Duplicate manifest key'):
            review.verify_manifest(self.root, b'{"version":1,"version":1,"steps":[]}', self.tail)

    def test_bounded_sql_bytes(self):
        p = self.root / self.files[0]['path']
        for body in (b'', b'\x00', b'\xff', b'x' * (review.MAX_FILE + 1)):
            p.write_bytes(body)
            with self.assertRaises(ValueError):
                self.verify()


class LocalRunnerTest(unittest.TestCase):
    def test_root_and_nonisolated_network_fail_before_spawn(self):
        with patch.object(review.os, 'geteuid', return_value=0), patch.object(review.subprocess, 'run') as run:
            with self.assertRaisesRegex(ValueError, 'unprivileged'):
                review.run_disposable([], b'SELECT 1;', Path('/unused'))
            run.assert_not_called()
        with patch.object(review.os, 'geteuid', return_value=1000), patch.object(review.socket, 'if_nameindex', return_value=[(1, 'lo'), (2, 'eth0')]), patch.object(review.subprocess, 'run') as run:
            with self.assertRaisesRegex(ValueError, 'network namespace'):
                review.run_disposable([], b'SELECT 1;', Path('/unused'))
            run.assert_not_called()

    def exercise_runner(self, fail_sql=False, external=False, version="170006", marker="d3-fixture-v1"):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp)
            bin_dir, work = base / 'bin', base / 'scratch'
            bin_dir.mkdir(); work.mkdir()
            for name in ('initdb', 'pg_ctl', 'psql', 'postgres'):
                p = bin_dir / name
                p.touch(); p.chmod(0o700)
            calls = []
            def command(argv, **kwargs):
                calls.append((argv, kwargs))
                name = Path(argv[0]).name
                if name == 'initdb':
                    (work / 'data').mkdir()
                if name == 'pg_ctl' and argv[-1] == 'start':
                    (work / 'data/postmaster.pid').touch()
                if name == 'pg_ctl' and argv[-1] == 'stop':
                    (work / 'data/postmaster.pid').unlink()
                if name == 'psql' and '-Atc' in argv:
                    return subprocess.CompletedProcess(argv, 0, stdout=str(work / 'data')+'||'+version+'|'+marker+'\n')
                if name == 'psql' and '-f' in argv and fail_sql:
                    raise subprocess.CalledProcessError(1, argv)
                return subprocess.CompletedProcess(argv, 0)
            with patch.dict(review.EXTERNAL_TRANSACTIONS, {'fixture.sql': review.blob_sha(b'SELECT 1;')} if external else {}), patch.object(review.os, 'geteuid', return_value=1000), patch.object(review.socket, 'if_nameindex', return_value=[(1, 'lo')]), patch.object(review.tempfile, 'mkdtemp', return_value=str(work)), patch.object(review.subprocess, 'run', side_effect=command), patch.dict(os.environ, {'PGHOST': 'untrusted.example', 'PGPASSWORD': 'fixture-not-a-secret'}):
                if version != "170006" or marker != "d3-fixture-v1":
                    with self.assertRaises(ValueError):
                        review.run_disposable([('fixture.sql', b'SELECT 1;')], b'SELECT 2;', bin_dir)
                elif fail_sql:
                    with self.assertRaises(subprocess.CalledProcessError):
                        review.run_disposable([('fixture.sql', b'SELECT 1;')], b'SELECT 2;', bin_dir)
                else:
                    review.run_disposable([('fixture.sql', b'SELECT 1;')], b'SELECT 2;', bin_dir)
            self.assertFalse(work.exists())
            self.assertEqual(calls[-1][0][-1], 'stop')
            self.assertIn("listen_addresses=''", calls[1][0][calls[1][0].index('-o')+1])
            for argv, kwargs in calls:
                self.assertNotIn('PGHOST', kwargs['env'])
                self.assertNotIn('PGPASSWORD', kwargs['env'])
                if Path(argv[0]).name == 'psql':
                    self.assertEqual(argv[argv.index('-h')+1], str(work/'socket'))
                    self.assertIn('ON_ERROR_STOP=1', argv)
                    self.assertIn('-X', argv)
            executed = [argv for argv, _ in calls if '-f' in argv]
            if version != "170006" or marker != "d3-fixture-v1":
                self.assertEqual(executed, [])
                return
            self.assertEqual(len(executed), 1 if fail_sql else 2)
            self.assertEqual('--single-transaction' in executed[0], external)
            if not fail_sql:
                self.assertNotIn('--single-transaction', executed[1])

    def test_mocked_local_command_boundary_and_cleanup(self):
        self.exercise_runner()

    def test_mocked_external_file_wrapped_without_wrapping_probe(self):
        self.exercise_runner(external=True)

    def test_unsupported_major_stops_before_sql(self):
        self.exercise_runner(version="160009")

    def test_missing_fixture_marker_stops_before_sql(self):
        self.exercise_runner(marker="")

    def test_mocked_sql_failure_stops_cluster(self):
        self.exercise_runner(fail_sql=True)


if __name__ == '__main__':
    unittest.main()
