"""Bounded, allowlisted scanner probe classifications. CI fixtures only."""
import re

# Never include raw stderr or filesystem paths in returned diagnostics.
TARGETS = {
    "/": "root",
    "/proc": "proc",
    "/dev": "device",
    "/tmp": "temporary",
    "/etc": "configuration",
    "/usr": "runtime",
    "/lib": "runtime",
    "/lib64": "runtime",
    "/etc/ld.so.cache": "loader-cache",
    "/work": "work",
    "/work/input": "fixture-input",
    "/work/structure.py": "parser",
    "/var/lib/clamav": "signatures",
}


def classify_mount(raw):
    text = raw[:512].lower()
    denied = b"permission denied" in text or b"operation not permitted" in text
    if not denied or b"mount" not in text:
        return None
    # A finite vocabulary: match known bubblewrap operation descriptions
    # and exact sandbox target names. Unknown wording remains unspecified.
    operation = "unspecified"
    for pattern, name in (
        (rb"\bremount(?:ing)?\b", "remount"),
        (rb"\bbind[- ]mount(?:ing)?\b", "bind"),
        (rb"\bmount(?:ing)?\s+(?:a\s+)?tmpfs\b", "tmpfs"),
        (rb"\bmount(?:ing)?\s+(?:a\s+)?proc\b", "proc"),
        (rb"\bmount(?:ing)?\s+(?:a\s+)?devpts\b", "devpts"),
        (rb"\bpivot_root\b", "pivot"),
        (rb"\bmount(?:ing)?\b", "mount"),
    ):
        if re.search(pattern, text):
            operation = name
            break
    targets = set()
    # Only recognize complete known target tokens, never arbitrary source paths.
    for token in re.findall(rb"(?<![a-z0-9_./-])/(?:[a-z0-9_./-]+)?", text):
        path = token.decode("ascii")
        if path.startswith("/newroot/"):
            path = path[len("/newroot"):]
        elif path == "/newroot":
            path = "/"
        if path in TARGETS:
            targets.add(TARGETS[path])
    target = next(iter(targets)) if len(targets) == 1 else "ambiguous" if targets else "unspecified"
    errno = "eacces" if b"permission denied" in text else "eperm"
    return operation, target, errno


def classify_engine(raw):
    """Report only finite engine dependency categories, never raw messages."""
    text = raw[:512].lower()
    if not text:
        return "none"
    if b"error while loading shared libraries" in text:
        return "shared-library"
    if b"unrecognized option" in text or b"unknown option" in text or b"can't parse command line" in text:
        return "command-line"
    if b"/proc/" in text or b"/proc:" in text:
        return "process-filesystem"
    if b"/etc/ssl" in text or b"certificate" in text or b"ca bundle" in text:
        return "certificate-data"
    if b"/var/lib/clamav" in text or b"cl_load" in text or b"loaddb" in text or b"database" in text:
        return "signature-database"
    if b"/work/input" in text:
        return "fixture-input"
    if b"/tmp/" in text or b"tempdir" in text:
        return "temporary-storage"
    if b"getpwuid" in text or b"getpwnam" in text or b"/etc/passwd" in text:
        return "account-metadata"
    if b"no such file" in text or b"not found" in text:
        return "other-missing-dependency"
    return "other-engine-diagnostic"


def summarize_scan(raw):
    """Bounded positive evidence only, never raw scan output."""
    text = raw[:16385]
    if len(text) > 16384:
        return "oversized"
    checks = (
        ("scanned-one", rb"(?m)^Scanned files:[ \t]*1[ \t]*\r?$"),
        ("infected-zero", rb"(?m)^Infected files:[ \t]*0[ \t]*\r?$"),
        ("fixture-ok", rb"(?m)^/work/input: OK[ \t]*\r?$"),
        ("signatures-loaded", rb"(?m)^Known viruses:[ \t]*[1-9][0-9]*[ \t]*\r?$"),
        ("reported-error", rb"(?im)^(?:ERROR|WARNING|Total errors:[ \t]*[1-9])"),
    )
    return ",".join(label + "=" + ("yes" if re.search(pattern, text) else "no")
                    for label, pattern in checks)


def diagnostic_tags(raw):
    """Only report known engine terms; unmatched diagnostics stay unidentified."""
    text = raw[:2048].lower()
    tags = (
        ("warning", b"warning"),
        ("error", b"error"),
        ("bytecode", b"bytecode"),
        ("jit", b"jit"),
        ("interpreter", b"interpreter"),
        ("memory-mapping", b"mapping"),
        ("llvm", b"llvm"),
        ("procfs", b"/proc"),
        ("cpu", b"cpu"),
        ("rlimit", b"rlimit"),
        ("signature", b"signature"),
        ("database", b"database"),
        ("certificate", b"certificate"),
        ("openssl", b"openssl"),
        ("rar", b"rar"),
        ("deprecated", b"deprecated"),
        ("limit", b"limit"),
        ("unavailable", b"unavailable"),
        ("failed", b"failed"),
        ("disabled", b"disabled"),
        ("unsupported", b"unsupported"),
        ("fallback", b"falling back"),
        ("fips", b"fips"),
        ("timestamp", b"timestamp"),
        ("not-implemented", b"not implemented"),
        ("permission-denied", b"permission denied"),
        ("operation-not-permitted", b"operation not permitted"),
        ("not-found", b"not found"),
        ("no-such-file", b"no such file"),
        ("read-only", b"read-only"),
        ("engine", b"libclamav"),
    )
    return ",".join(label for label, token in tags if token in text) or "unclassified"
