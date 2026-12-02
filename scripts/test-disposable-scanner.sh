#!/usr/bin/env bash
# Dedicated disposable CI VM only. Never run on a production host.
set -euo pipefail
cd "$(dirname "$0")/.."
variant="${1:-baseline}"
[[ "$#" -le 1 && ( "$variant" == baseline || "$variant" == no-procfs-candidate || "$variant" == cvd-certs-candidate || "$variant" == bounded-cvd-certs-candidate ) ]] || exit 2
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "$(id -u)" != 0 ]] || { echo "Requires disposable GitHub Linux runner" >&2; exit 2; }
# Refuse to overwrite a pre-existing service/account or files.
if getent passwd talaworks-scanner >/dev/null || [[ -e /opt/talaworks-scanner || -e /etc/talaworks || -e /etc/systemd/system/talaworks-scanner.service || -e /etc/systemd/system/talaworks-scanner.service.d ]]; then
  echo "Scanner fixture conflicts with existing installation" >&2; exit 2
fi
work="$(mktemp -d)"
chmod 700 "$work"
cleanup() {
  sudo systemctl stop talaworks-scanner.service >/dev/null 2>&1 || true
  sudo rm -f /etc/systemd/system/talaworks-scanner.service /etc/systemd/system/talaworks-scanner.service.d/90-disposable-probe.conf /etc/systemd/system/talaworks-scanner.service.d/80-disposable-isolation.conf /etc/systemd/system/talaworks-scanner.service.d/85-disposable-limit.conf
  sudo rmdir /etc/systemd/system/talaworks-scanner.service.d 2>/dev/null || true
  sudo systemctl daemon-reload
  sudo rm -rf /opt/talaworks-scanner /etc/talaworks
  sudo userdel talaworks-scanner >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
sudo useradd --system --no-create-home --shell /usr/sbin/nologin talaworks-scanner
sudo install -d -m 0755 /opt/talaworks-scanner
sudo install -m 0644 scanner/service.py scanner/structure.py /opt/talaworks-scanner/
if [[ "$variant" != baseline ]]; then
  /usr/bin/python3 scripts/build-disposable-scanner-candidate.py "$work/candidate-service.py" "$variant"
  if [[ "$variant" == cvd-certs-candidate || "$variant" == bounded-cvd-certs-candidate ]]; then
    # Accept only package-owned public certificate files, not arbitrary config.
    /usr/bin/python3 - <<'PY_CERTS'
import pathlib, stat, subprocess
root = pathlib.Path("/etc/clamav/certs")
for path in (root.parent, root):
    s = path.lstat()
    assert stat.S_ISDIR(s.st_mode) and s.st_uid == 0 and not s.st_mode & 0o022
files = list(root.iterdir())
assert 1 <= len(files) <= 32
for p in files:
    s = p.lstat()
    assert stat.S_ISREG(s.st_mode) and s.st_uid == 0 and not s.st_mode & 0o022
    assert 1 <= s.st_size <= 65536
    owner = subprocess.check_output(["dpkg-query", "-S", str(p)], text=True).split(": ", 1)[0]
    assert owner in ("clamav-freshclam", "clamav-base", "clamav", "libclamav12", "libclamav12:amd64")
    data = p.read_bytes()
    assert b"-----BEGIN CERTIFICATE-----" in data and b"PRIVATE KEY" not in data
print("Package-owned public CVD certificate files verified.")
PY_CERTS
  fi
  sudo install -m 0644 "$work/candidate-service.py" /opt/talaworks-scanner/service.py
  sudo install -m 0644 scripts/disposable-scanner-isolation-probe.py /opt/talaworks-scanner/isolation-probe.py
fi
sudo install -d -m 0700 /etc/talaworks
(umask 077; openssl rand -hex 32 > "$work/token")
sudo install -m 0600 "$work/token" /etc/talaworks/scanner-token
sudo install -m 0644 scanner/talaworks-scanner.service /etc/systemd/system/talaworks-scanner.service
if [[ "$variant" != baseline ]]; then
  sudo install -d -m 0755 /etc/systemd/system/talaworks-scanner.service.d
  printf '%s\n' '[Service]' 'ExecStartPre=/usr/bin/python3 -I /opt/talaworks-scanner/isolation-probe.py' | sudo tee /etc/systemd/system/talaworks-scanner.service.d/80-disposable-isolation.conf >/dev/null
fi
sudo systemctl daemon-reload
sudo systemd-analyze verify talaworks-scanner.service
# Use the shipped service sandbox settings and actual bubblewrap implementation.
# Probe benign data under the dedicated UID before fetching signatures.
echo "== Bubblewrap structural parser and isolation probe =="
sudo -u talaworks-scanner /usr/bin/python3 -I - "$variant" <<'PY'
import hashlib, os, pathlib, subprocess, sys, tempfile
from unittest.mock import patch
sys.path.insert(0, "/opt/talaworks-scanner")
from service import sandbox, scan
# Diagnostic only for a fixed benign fixture. Production keeps stderr private.
run = subprocess.run
def diagnostic_run(*args, **kwargs):
    result = run(*args, **kwargs)
    stream = kwargs["stderr"]
    stream.seek(0)
    diagnostic = stream.read(512).decode("utf-8", "backslashreplace")
    if diagnostic:
        print("Sandbox diagnostic:", repr(diagnostic), flush=True)
    stream.seek(0)
    return result
with tempfile.TemporaryDirectory(prefix="tw-probe-") as directory:
    p = pathlib.Path(directory) / "input"
    p.write_bytes(b"Benign scanner integration probe\n")
    p.chmod(0o400)
    try:
        with patch("service.subprocess.run", side_effect=diagnostic_run):
            code, out = sandbox(p, ["/usr/bin/python3", "-I", "/work/structure.py", "text/plain"], 8)
    except Exception:
        data = p.read_bytes()
        assert scan(data, "text/plain", hashlib.sha256(data).hexdigest())["status"] == "unknown"
        print("Actual sandbox failure returned unknown; no unsandboxed fallback.", flush=True)
        raise
    assert code == 0 and out.strip() == "text/plain", "sandboxed structure probe failed"
    if sys.argv[1] == "baseline":
        code, out = sandbox(p, ["/usr/bin/python3", "-I", "-c",
            "import os; from pathlib import Path; assert Path('/work/input').read_bytes(); "
            "assert not Path('/etc/talaworks/scanner-token').exists(); "
            "assert not Path('/root').exists(); assert not Path('/home').exists(); "
            "assert 'CREDENTIALS_DIRECTORY' not in os.environ; "
            "assert os.stat('/proc/self/ns/net').st_ino != " + str(os.stat('/proc/self/ns/net').st_ino) + "; print('isolated')"], 8)
        assert code == 0 and out.strip() == "isolated", "sandbox isolation probe failed"
    else:
        code, out = sandbox(p, ["/usr/bin/python3", "-I", "-c", "from pathlib import Path; assert not list(Path('/proc').iterdir()); print('isolated')"], 8)
        assert code == 0 and out.strip() == "isolated", "empty procfs probe failed"
print("Actual bubblewrap structural parser and host/credential isolation probe passed.")
PY
# Use official freshclam only; no unofficial or synthetic signature substitute.
echo "== Official ClamAV signature refresh =="
sudo systemctl stop clamav-freshclam.service
sudo timeout 150s /usr/bin/freshclam --stdout
# Readiness is an actual HTTP connection to the shipped systemd service.
sudo systemctl start talaworks-scanner.service
sudo systemctl is-active --quiet talaworks-scanner.service
if [[ "$variant" != baseline ]]; then
  sudo journalctl -u talaworks-scanner.service --no-pager -o cat --grep='^TW_SCANNER_CANDIDATE isolation:' -n 1 | grep -F "immutable input and unreachable parent loopback passed"
fi
# Wait only for a bounded unauthenticated loopback response, not a clean verdict.
ready=false
for i in {1..30}; do
  if [[ "$(curl -s --max-time 1 -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1:3322/v1/scan || true)" == 401 ]]; then ready=true; break; fi
  sleep 0.2
done
if ! $ready; then echo "Scanner loopback service not ready" >&2; sudo systemctl status --no-pager talaworks-scanner.service || true; exit 1; fi
echo "== Actual scanner client and systemd integration =="
if ! node --experimental-strip-types scripts/disposable-scanner-client.ts "$work/token"; then
  echo "== Diagnostic probe under unchanged systemd service restrictions =="
  # Run only after the original shipped service failed the actual client test.
  # Add a one-shot diagnostic command; no security directive is overridden.
  sudo systemctl stop talaworks-scanner.service
  sudo install -m 0644 scripts/disposable-scanner-service-probe.py /opt/talaworks-scanner/disposable-probe.py
  sudo install -m 0644 scripts/scanner-probe-diagnostics.py /opt/talaworks-scanner/scanner_probe_diagnostics.py
  sudo install -d -m 0755 /etc/systemd/system/talaworks-scanner.service.d
  printf '%s\n' '[Service]' 'ExecStartPre=/usr/bin/python3 -I /opt/talaworks-scanner/disposable-probe.py' | sudo tee /etc/systemd/system/talaworks-scanner.service.d/90-disposable-probe.conf >/dev/null
  sudo systemctl daemon-reload
  sudo systemd-analyze verify talaworks-scanner.service
  sudo systemctl start talaworks-scanner.service || true
  sudo journalctl -u talaworks-scanner.service --no-pager -o cat --grep='^TW_SCANNER_PROBE ' -n 32 --reverse || true
  # Diagnostic results cannot turn the original failed integration green.
  exit 1
fi
if [[ "$variant" == bounded-cvd-certs-candidate ]]; then
  echo "== Extended fixed benign formats and upload boundary =="
  /usr/bin/python3 scripts/disposable-scanner-formats.py "$work/formats"
  format_ok=true
  node --experimental-strip-types scripts/disposable-scanner-formats.ts "$work/token" "$work/formats" || format_ok=false
  echo "== Actual engine limit regression under unchanged service restrictions =="
  sudo systemctl stop talaworks-scanner.service
  sudo install -m 0644 scripts/disposable-scanner-limit-probe.py /opt/talaworks-scanner/limit-probe.py
  printf '%s\n' '[Service]' 'ExecStartPre=/usr/bin/python3 -I /opt/talaworks-scanner/limit-probe.py' | sudo tee /etc/systemd/system/talaworks-scanner.service.d/85-disposable-limit.conf >/dev/null
  sudo systemctl daemon-reload
  sudo systemd-analyze verify talaworks-scanner.service
  limit_ok=true
  sudo systemctl start talaworks-scanner.service || limit_ok=false
  sudo journalctl -u talaworks-scanner.service --no-pager -o cat --grep='^TW_SCANNER_LIMIT ' -n 12 || true
  sudo journalctl -u talaworks-scanner.service --no-pager -o cat --grep='^TW_SCANNER_LIMIT fixed benign diagnostic ceilings passed$' -n 1 | grep -F 'TW_SCANNER_LIMIT fixed benign diagnostic ceilings passed' || limit_ok=false
  "$format_ok" && "$limit_ok" || exit 1
fi
echo "Disposable scanner integration completed; no production deployment or credentials used."
