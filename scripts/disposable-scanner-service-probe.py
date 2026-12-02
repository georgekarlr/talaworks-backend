"""CI-only ExecStartPre probe. Fixed benign fixtures; never install in production."""
import hashlib
import os
import pathlib
import subprocess
import sys
from unittest.mock import patch

sys.path.insert(0, "/opt/talaworks-scanner")
from service import scan
from scanner_probe_diagnostics import classify_mount, classify_engine, summarize_scan, diagnostic_tags

PREFIX = "TW_SCANNER_PROBE"
run = subprocess.run
stage = "unstarted"


def emit(message):
    print(PREFIX + " " + message, flush=True)


def category(raw):
    # Fixed categories only. Never print raw stderr, contents, credentials or paths.
    text = raw.lower()
    if not text:
        return "none"
    if b"loopback" in text and b"operation not permitted" in text:
        return "loopback-denied"
    if b"namespace" in text and (b"permission denied" in text or b"operation not permitted" in text):
        return "namespace-denied"
    if b"mount" in text and (b"permission denied" in text or b"operation not permitted" in text):
        return "mount-denied"
    if b"permission denied" in text or b"operation not permitted" in text:
        return "permission-denied"
    if b"no such file" in text or b"not found" in text:
        return "dependency-or-path-unavailable"
    if b"bwrap:" in text:
        return "bubblewrap-diagnostic"
    return "other-diagnostic"


def observed_run(argv, **kwargs):
    global stage
    stage = "malware" if "/usr/bin/clamscan" in argv else "structure"
    try:
        result = run(argv, **kwargs)
    except subprocess.TimeoutExpired:
        emit(stage + " timeout")
        raise
    except OSError:
        emit(stage + " process-error")
        raise
    errors = kwargs["stderr"]
    errors.seek(0)
    raw = errors.read(2048)
    diagnostic = category(raw)
    mount = classify_mount(raw)
    if mount is not None:
        operation, target, errno = mount
        emit(stage + " mount-operation=" + operation + " target=" + target + " errno=" + errno)
    if stage == "malware":
        emit(stage + " dependency=" + classify_engine(raw))
        # Only fixed benign CI input reaches this probe. Match public package
        # resources by explicit name; never print arbitrary engine text.
        for label, token in (
            ("clamav-config", b"clamav.conf"),
            ("openssl-config", b"openssl.cnf"),
            ("openssl-default-certificates", b"cert.pem"),
            ("openssl-provider", b"ossl-modules"),
            ("certificate-directory", b"certs"),
            ("user-config-home", b"home"),
            ("rust-runtime", b"rust"),
            ("locale-data", b"locale"),
            ("clamav-engine", b"libclamav"),
            ("clamav-package-data", b"/usr/share/clamav"),
            ("openssl-init", b"openssl"),
            ("clamav-config-directory", b"/etc/clamav"),
            ("memory-info", b"meminfo"),
            ("system-config", b"/etc/"),
            ("device-resource", b"/dev/"),
        ):
            if token in raw.lower():
                emit(stage + " public-resource=" + label)
        output = kwargs["stdout"]
        output.seek(0)
        result_text = output.read(16385)
        output.seek(0)
        emit(stage + " stdout-category=" + classify_engine(result_text))
        if "/work/input" in argv:
            emit(stage + " summary=" + summarize_scan(result_text))
            emit(stage + " stderr-tags=" + diagnostic_tags(raw))
            emit(stage + " stderr-present=" + ("yes" if raw else "no"))
    errors.seek(0)
    emit(stage + " exit=" + str(result.returncode) + " diagnostic=" + diagnostic)
    return result


def main():
    assert os.geteuid() != 0
    status = pathlib.Path("/proc/self/status").read_text()
    assert "NoNewPrivs:\t1" in status
    emit("non-root and NoNewPrivileges confirmed")
    for label, data, mime in (
        ("invalid-text", b"<invalid text>", "text/plain"),
        ("benign-text", b"TalaWorks disposable scanner integration sample\n", "text/plain"),
    ):
        global stage
        stage = "before-subprocess"
        emit(label + " begin")
        with patch("service.subprocess.run", side_effect=observed_run):
            verdict = scan(data, mime, hashlib.sha256(data).hexdigest())
        outcome = verdict.get("status")
        assert outcome in ("unknown", "rejected", "clean")
        emit(label + " verdict=" + outcome + " last-stage=" + stage)
    # Diagnostic only: test engine startup with the same sandbox and read-only
    # signature mount, without changing any scan options or verdict requirements.
    from service import sandbox
    import tempfile
    with tempfile.TemporaryDirectory(prefix="tw-engine-probe-") as directory:
        p = pathlib.Path(directory) / "input"
        p.write_bytes(b"Fixed benign dependency probe\n")
        p.chmod(0o400)
        for label, command in (
            ("version", ["/usr/bin/clamscan", "--version"]),
            ("help", ["/usr/bin/clamscan", "--help"]),
        ):
            emit("engine-" + label + " begin")
            try:
                with patch("service.subprocess.run", side_effect=observed_run):
                    code, _ = sandbox(p, command, 8, malware=True)
                emit("engine-" + label + " exit=" + str(code))
            except Exception:
                emit("engine-" + label + " unavailable")
    # Diagnostic only: actual unchanged HTTP integration remains the acceptance gate.


if __name__ == "__main__":
    main()
