"""Loopback-only scanner. No storage or database credentials. No unsandboxed fallback."""
import hashlib
import hmac
import json
import os
import pathlib
import re
import subprocess
import tempfile
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

MAX_BYTES = 10 * 1024 * 1024
ROOT = pathlib.Path(__file__).resolve().parent
MIMES = {
    "application/pdf", "image/png", "image/jpeg", "image/webp", "text/plain", "text/csv",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation",
}


def sandbox(input_path, command, timeout, malware=False):
    # No host root/home/proc/network or service secret. Only installed runtime, immutable
    # input, parser code and (for ClamAV only) read-only signature database.
    argv = ["/usr/bin/bwrap", "--unshare-all", "--die-with-parent", "--new-session",
            "--clearenv", "--setenv", "PATH", "/usr/bin", "--setenv", "LANG", "C",
            "--ro-bind", "/usr", "/usr", "--ro-bind-try", "/lib", "/lib",
            "--ro-bind-try", "/lib64", "/lib64", "--dir", "/etc",
            "--ro-bind-try", "/etc/ld.so.cache", "/etc/ld.so.cache",
            "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp",
            "--dir", "/work", "--ro-bind", str(input_path), "/work/input"]
    if malware:
        argv += ["--dir", "/var/lib", "--ro-bind", "/var/lib/clamav", "/var/lib/clamav"]
    else:
        argv += ["--ro-bind", str(ROOT / "structure.py"), "/work/structure.py"]
    # Fixed commands, no shell; child stdout is bounded by service file limit.
    with tempfile.TemporaryFile() as output, tempfile.TemporaryFile() as errors:
        result = subprocess.run(argv + ["--"] + command, stdin=subprocess.DEVNULL,
                                stdout=output, stderr=errors,
                                env={"PATH": "/usr/bin", "LANG": "C"}, timeout=timeout,
                                check=False)
        output.seek(0)
        raw = output.read(16385)
        if len(raw) > 16384:
            raise ValueError("oversized scanner result")
        errors.seek(0)
        if errors.read(1):
            raise ValueError("scanner emitted diagnostics")
        return result.returncode, raw.decode("utf-8", errors="strict")


def scan(data, expected, digest, runner=sandbox):
    base = {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}
    try:
        if expected not in MIMES or not 1 <= len(data) <= MAX_BYTES or hashlib.sha256(data).hexdigest() != digest:
            return {**base, "status": "unknown"}
        with tempfile.TemporaryDirectory(prefix="tw-scan-") as directory:
            path = pathlib.Path(directory) / "input"
            path.write_bytes(data)
            path.chmod(0o400)
            start = time.monotonic()
            code, detected = runner(path, ["/usr/bin/python3", "-I", "/work/structure.py", expected], 8)
            if code == 1:
                return {**base, "status": "rejected"}
            if code != 0 or detected.strip() != expected:
                return {**base, "status": "unknown"}
            remaining = 24 - (time.monotonic() - start)
            if remaining <= 0:
                return {**base, "status": "unknown"}
            code, output = runner(path, [
                "/usr/bin/clamscan", "--database=/var/lib/clamav", "--official-db-only=yes",
                "--fail-if-cvd-older-than=2", "--alert-exceeds-max=yes", "--alert-encrypted=yes",
                "--alert-macros=yes", "--max-filesize=40M", "--max-scansize=64M",
                "--max-files=1000", "--max-recursion=12", "--max-scantime=12000",
                "--tempdir=/tmp", "--follow-file-symlinks=0", "/work/input"
            ], remaining, malware=True)
            if code == 1:
                return {**base, "status": "rejected"}
            if code != 0 or not re.search(r"(?m)^Scanned files:\s*1\s*$", output) or not re.search(r"(?m)^Infected files:\s*0\s*$", output) or not re.search(r"(?m)^/work/input: OK\s*$", output) or re.search(r"(?im)^(?:ERROR|WARNING|Total errors:\s*[1-9])", output):
                return {**base, "status": "unknown"}
            return {**base, "status": "clean", "mime": detected.strip(), "structuralValidation": "passed", "malwareScan": "clean"}
    except Exception:
        return {**base, "status": "unknown"}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    server_version = "TalaWorksScanner"
    sys_version = ""

    def setup(self):
        super().setup()
        self.connection.settimeout(5)

    def log_message(self, *_):
        pass

    def respond(self, status, result):
        body = json.dumps(result, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        self.close_connection = True
        if self.path != "/v1/scan":
            return self.respond(404, {"status": "unknown"})
        auth = self.headers.get_all("Authorization", [])
        if len(auth) != 1 or not hmac.compare_digest(auth[0].encode(), ("Bearer " + self.server.token).encode()):
            return self.respond(401, {"status": "unknown"})
        fields = {k: self.headers.get_all(k, []) for k in ("Content-Type", "Content-Length", "X-Expected-Mime", "X-Content-Sha256")}
        if any(len(values) != 1 for values in fields.values()) or self.headers.get("Transfer-Encoding") is not None or self.headers.get("Content-Encoding") is not None:
            return self.respond(400, {"status": "unknown"})
        kind, length, mime, digest = (fields[k][0] for k in fields)
        if kind != "application/octet-stream" or not re.fullmatch(r"[0-9]{1,8}", length) or not 1 <= int(length) <= MAX_BYTES or mime not in MIMES or not re.fullmatch(r"[a-f0-9]{64}", digest):
            return self.respond(400, {"status": "unknown"})
        try:
            # Single request at a time; exact byte cap plus wall-clock read deadline.
            deadline = time.monotonic() + 5
            data = bytearray()
            while len(data) < int(length):
                self.connection.settimeout(max(0.001, deadline - time.monotonic()))
                chunk = self.rfile.read1(min(65536, int(length) - len(data)))
                if not chunk or time.monotonic() >= deadline:
                    raise ValueError()
                data.extend(chunk)
            result = scan(bytes(data), mime, digest)
            self.connection.settimeout(5)
            self.respond(200, result)
        except (OSError, ValueError):
            self.close_connection = True


def main():
    if os.geteuid() == 0:
        raise SystemExit("scanner must not run as root")
    # Use systemd credential file; no secret in command-line args or child environment.
    directory = os.environ.get("CREDENTIALS_DIRECTORY")
    if not directory:
        raise SystemExit("scanner credential unavailable")
    secret = (pathlib.Path(directory) / "scanner-token").read_text().strip()
    port = int(os.environ.get("TALAWORKS_SCANNER_PORT", "3322"))
    if not re.fullmatch(r"[A-Za-z0-9_-]{43,128}", secret) or not 1024 <= port <= 65535:
        raise SystemExit("scanner configuration invalid")
    for binary in ("/usr/bin/bwrap", "/usr/bin/clamscan", "/usr/bin/python3"):
        if not os.access(binary, os.X_OK):
            raise SystemExit("scanner dependency unavailable")
    if not pathlib.Path("/var/lib/clamav").is_dir():
        raise SystemExit("signature database unavailable")
    server = HTTPServer(("127.0.0.1", port), Handler)
    server.token = secret
    server.serve_forever()


if __name__ == "__main__":
    main()
