"""Construct disposable scanner candidates; never modify the source tree."""
import pathlib
import sys

source = pathlib.Path("scanner/service.py").read_text()
old = '"--proc", "/proc", "--dev", "/dev"'
new = '"--dir", "/proc", "--dev", "/dev"'
if source.count(old) != 1:
    raise SystemExit("Scanner candidate source changed; review required")
if len(sys.argv) != 3 or sys.argv[2] not in ("no-procfs-candidate", "cvd-certs-candidate", "bounded-cvd-certs-candidate"):
    raise SystemExit("Expected disposable candidate destination and variant")
destination = pathlib.Path(sys.argv[1])
if destination.name != "candidate-service.py" or destination.exists():
    raise SystemExit("Expected new disposable candidate file")
source = source.replace(old, new, 1)
if sys.argv[2] in ("cvd-certs-candidate", "bounded-cvd-certs-candidate"):
    # Only ClamAV's package-provided public CVD verification certificates.
    # No host /etc mount, private keys, or new environment configuration.
    old = 'argv += ["--dir", "/var/lib", "--ro-bind", "/var/lib/clamav", "/var/lib/clamav"]'
    new = 'argv += ["--dir", "/var/lib", "--ro-bind", "/var/lib/clamav", "/var/lib/clamav", "--dir", "/etc/clamav", "--ro-bind", "/etc/clamav/certs", "/etc/clamav/certs"]'
    if source.count(old) != 1:
        raise SystemExit("Scanner certificate candidate source changed; review required")
    source = source.replace(old, new, 1)
    print("Disposable candidate: add read-only public CVD certificates in malware sandbox only.")
if sys.argv[2] == "bounded-cvd-certs-candidate":
    # Match the unchanged systemd 32 MiB file-size resource ceiling.
    # Retain alert-exceeds-max and all other detection, freshness and timeout options.
    for old, new in (
        ('"--max-filesize=40M"', '"--max-filesize=32M"'),
        ('"--max-scansize=64M"', '"--max-scansize=32M"'),
    ):
        if source.count(old) != 1:
            raise SystemExit("Scanner limit candidate source changed; review required")
        source = source.replace(old, new, 1)
    assert '"--alert-exceeds-max=yes"' in source
    print("Disposable candidate: conservative engine limits aligned with existing file-size resource ceiling.")
destination.write_text(source)
print("Disposable candidate: empty process filesystem; namespace restrictions unchanged.")
