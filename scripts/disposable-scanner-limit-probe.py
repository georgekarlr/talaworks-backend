"""CI-only engine-limit regression, fixed ordinary text and actual sandbox.

A lower diagnostic ceiling exercises limit handling without a large expanded
archive. The candidate's own 32 MiB cumulative budget is not changed.
"""
import hashlib
import os
import pathlib
import sys

sys.path.insert(0, "/opt/talaworks-scanner")
from service import sandbox, scan

MIB = 1024 * 1024
assert os.geteuid() != 0
assert "NoNewPrivs:\t1" in pathlib.Path("/proc/self/status").read_text()


def diagnostic_runner(path, command, timeout, malware=False):
    if not malware:
        return sandbox(path, command, timeout, malware=False)
    assert "--max-filesize=32M" in command
    assert "--max-scansize=32M" in command
    assert "--alert-exceeds-max=yes" in command
    # Lower only the file-size or cumulative ceiling for the benign test.
    old = "--max-filesize=32M" if mode == "file" else "--max-scansize=32M"
    adjusted = ["--" + old[2:].split("=")[0] + "=1M" if arg == old else arg for arg in command]
    assert len(adjusted) == len(command) and sum(a != b for a, b in zip(adjusted, command)) == 1
    return sandbox(path, adjusted, timeout, malware=True)


data = b"Ordinary scanner limit regression text.\n"
input_bytes = (data * (2 * MIB // len(data) + 1))[:2 * MIB]
digest = hashlib.sha256(input_bytes).hexdigest()
normal = scan(input_bytes, "text/plain", digest)
print("TW_SCANNER_LIMIT ordinary-text normal-ceiling=" + normal["status"], flush=True)
assert normal["status"] == "clean"
for mode in ("file", "cumulative"):
    result = scan(input_bytes, "text/plain", digest, diagnostic_runner)
    print("TW_SCANNER_LIMIT " + mode + " lowered-ceiling=" + result["status"], flush=True)
    assert result["status"] in ("rejected", "unknown"), "Limit must not produce a clean verdict"
print("TW_SCANNER_LIMIT fixed benign diagnostic ceilings passed", flush=True)
