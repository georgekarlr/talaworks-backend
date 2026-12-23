"""Compare synthetic upgraded dumps after the runner strips per-export noise."""
from pathlib import Path
import sys

# PostgreSQL expands BETWEEN to a nested AND. Restoring that printed SQL can
# flatten the AND. Only accept these two complete, reviewed lines in that order.
CHECKS = (
    ("multipart_upload_sessions_provider_file_id_check", "char_length(provider_file_id)",
     "provider_file_id ~ '^[A-Za-z0-9._-]+$'::text"),
    ("approval_output_reservations_generation_check", "length(generation)",
     "generation !~ '[^A-Za-z0-9._-]'::text"),
)


def compare(before: bytes, after: bytes) -> None:
    for name, length, alphabet in CHECKS:
        bounds = f"({length} >= 1) AND ({length} <= 512)"
        prefix = f"\n    CONSTRAINT {name} CHECK (("
        suffix = f" AND ({alphabet}))),\n"
        nested = f"{prefix}({bounds}){suffix}".encode()
        flat = f"{prefix}{bounds}{suffix}".encode()
        if before.count(nested) + before.count(flat) != 1:
            raise ValueError(f"Unexpected original constraint: {name}")
        if nested in before and flat in after:
            before = before.replace(nested, flat, 1)
    if before != after:
        raise ValueError("Upgraded pilot changed during recovery")


if __name__ == "__main__":
    compare(Path(sys.argv[1]).read_bytes(), Path(sys.argv[2]).read_bytes())
