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


if __name__ == "__main__":
    unittest.main()
