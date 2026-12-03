"""Fixed harmless probe of the no-procfs candidate under unchanged service restrictions."""
import os
import pathlib
import socket
import sys
import tempfile

sys.path.insert(0, "/opt/talaworks-scanner")
from service import sandbox

assert os.geteuid() != 0
assert "NoNewPrivs:\t1" in pathlib.Path("/proc/self/status").read_text()
# The parent listens only on loopback. The child must not reach it.
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    port = listener.getsockname()[1]
    with tempfile.TemporaryDirectory(prefix="tw-isolation-") as directory:
        p = pathlib.Path(directory) / "input"
        p.write_bytes(b"Fixed benign isolation fixture\n")
        p.chmod(0o400)
        command = """
import os, pathlib, socket, sys
p=pathlib.Path('/work/input')
assert p.read_bytes() == b'Fixed benign isolation fixture\\n'
assert not pathlib.Path('/proc/self').exists()
assert not list(pathlib.Path('/proc').iterdir())
assert not pathlib.Path('/sys').exists()
assert not pathlib.Path('/root').exists()
assert not pathlib.Path('/home').exists()
assert not pathlib.Path('/etc/talaworks/scanner-token').exists()
assert not pathlib.Path('/run/credentials').exists()
assert 'CREDENTIALS_DIRECTORY' not in os.environ
try:
    p.write_bytes(b'not permitted')
except OSError:
    pass
else:
    raise AssertionError('input not read-only')
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
    s.settimeout(1)
    assert s.connect_ex(('127.0.0.1', int(sys.argv[1]))) != 0
print('isolated')
"""
        code, out = sandbox(p, ["/usr/bin/python3", "-I", "-c", command, str(port)], 8)
        assert code == 0 and out.strip() == "isolated", "candidate isolation failed"
print("TW_SCANNER_CANDIDATE isolation: empty procfs, no host/credentials, immutable input and unreachable parent loopback passed", flush=True)
