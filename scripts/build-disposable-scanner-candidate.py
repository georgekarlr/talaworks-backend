"""Construct a disposable no-procfs scanner candidate; never modify the source tree."""
import pathlib
import sys

source = pathlib.Path("scanner/service.py").read_text()
old = '"--proc", "/proc", "--dev", "/dev"'
new = '"--dir", "/proc", "--dev", "/dev"'
if source.count(old) != 1:
    raise SystemExit("Scanner candidate source changed; review required")
if len(sys.argv) != 2:
    raise SystemExit("Expected disposable candidate destination")
destination = pathlib.Path(sys.argv[1])
if destination.name != "candidate-service.py" or destination.exists():
    raise SystemExit("Expected new disposable candidate file")
# Retain all namespace, credential, read-only input and engine options.
destination.write_text(source.replace(old, new, 1))
print("Disposable candidate: empty process filesystem; namespace restrictions unchanged.")
