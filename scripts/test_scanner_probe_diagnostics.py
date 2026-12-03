"""Regression tests for finite diagnostic vocabulary, not sandbox execution."""
import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location(
    "scanner_probe_diagnostics", pathlib.Path(__file__).with_name("scanner-probe-diagnostics.py")
)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
classify_mount = module.classify_mount
classify_engine = module.classify_engine
summarize_scan = module.summarize_scan
diagnostic_tags = module.diagnostic_tags


class MountDiagnosticTests(unittest.TestCase):
    def test_known_mount_operations(self):
        for raw, expected in [
            (b"bwrap: Failed to mount tmpfs on /newroot: Permission denied", ("tmpfs", "root", "eacces")),
            (b"bwrap: Can't mount proc on /newroot/proc: Operation not permitted", ("proc", "proc", "eperm")),
            (b"bwrap: Can't bind mount /oldroot/private/source on /newroot/work/input: Permission denied", ("bind", "fixture-input", "eacces")),
            (b"bwrap: Failed to remount /newroot/usr: Operation not permitted", ("remount", "runtime", "eperm")),
        ]:
            with self.subTest(expected=expected):
                self.assertEqual(classify_mount(raw), expected)

    def test_unknown_paths_never_returned(self):
        self.assertEqual(classify_mount(b"mount /private/secret/path: Permission denied"), ("mount", "unspecified", "eacces"))
        self.assertEqual(classify_mount(b"mount /newroot/usr /newroot/etc: Permission denied"), ("mount", "ambiguous", "eacces"))
        self.assertEqual(classify_mount(b"mount /proc/private: Permission denied"), ("mount", "unspecified", "eacces"))

    def test_non_mount_failure_and_bounded_input(self):
        self.assertIsNone(classify_mount(b"bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted"))
        self.assertIsNone(classify_mount(b"mount succeeded"))
        self.assertIsNone(classify_mount(b"x" * 512 + b"mount /proc: Permission denied"))


class EngineDiagnosticTests(unittest.TestCase):
    def test_known_engine_categories(self):
        cases = [
            (b"error while loading shared libraries: private.so", "shared-library"),
            (b"Can't parse command line options", "command-line"),
            (b"/proc/self/maps: No such file", "process-filesystem"),
            (b"/etc/ssl/certs: not found", "certificate-data"),
            (b"LibClamAV Error: cl_load(): No such file", "signature-database"),
            (b"/work/input: not found", "fixture-input"),
            (b"/tmp/secret: No such file", "temporary-storage"),
            (b"getpwuid: not found", "account-metadata"),
        ]
        for raw, expected in cases:
            with self.subTest(expected=expected):
                self.assertEqual(classify_engine(raw), expected)

    def test_unknown_path_redaction_and_bound(self):
        self.assertEqual(classify_engine(b"/private/random-path: No such file"), "other-missing-dependency")
        self.assertEqual(classify_engine(b"x" * 512 + b"/proc/self/maps"), "other-engine-diagnostic")
        self.assertEqual(classify_engine(b""), "none")


class ScanEvidenceTests(unittest.TestCase):
    def test_complete_summary_and_missing_evidence(self):
        raw = b"/work/input: OK\nKnown viruses: 123\nScanned files: 1\nInfected files: 0\n"
        self.assertEqual(summarize_scan(raw), "scanned-one=yes,infected-zero=yes,fixture-ok=yes,signatures-loaded=yes,reported-error=no")
        self.assertIn("scanned-one=no", summarize_scan(raw.replace(b"Scanned files: 1", b"Scanned files: 10")))
        self.assertIn("reported-error=yes", summarize_scan(raw + b"Total errors: 2\n"))
        self.assertEqual(summarize_scan(b"x" * 16385), "oversized")

    def test_tags_are_bounded_and_redacted(self):
        self.assertEqual(diagnostic_tags(b"LibClamAV Warning: bytecode interpreter"), "warning,bytecode,interpreter,engine")
        self.assertEqual(diagnostic_tags(b"/private/unlisted/path"), "unclassified")
        self.assertEqual(diagnostic_tags(b"x" * 2048 + b"warning"), "unclassified")


if __name__ == "__main__":
    unittest.main()
