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
