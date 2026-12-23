# Phase 49D.12 correction — completed inspection replay under RLS

## Verified evidence and cause
Backend 31d8ce4b3ad602b291c6777081c7d051ea5801ec, [CI 49555088746](https://github.com/georgekarlr/talaworks-backend/actions/runs/49555088746): both Node jobs and billing SQL passed; [Workers 49555088632](https://github.com/georgekarlr/talaworks-backend/actions/runs/49555088632) passed. Core SQL passed earlier accounting, multipart, publication and removal checks. The recovery test reached successful inspection, exact 512-character positive observation, frozen history and retained hold assertions. The subsequent replay raised P0002 (no_data_found) inside inspection_job_v2's SELECT INTO STRICT ... FOR UPDATE, not the expected 42501. The actual 13D10K UPDATE policy excludes completed jobs from row locking. This is a fixture assertion mismatch, not evidence of a hosted defect.

## Goal, decisions and before/after
Keep the actual RLS, functions, grants and accounting unchanged. Before: test expected the explicit scope-denied exception even though completed rows are filtered at lock admission. After: under the actual NOLOGIN restricted owner, assert completed rows are readable but not lockable; require the exact P0002 replay denial. Tighten frozen-spend assertion to the actual Attempt unavailable error. Do not broaden accepted error classes or change access.

```mermaid
flowchart LR
 A[Completed evidence] --> R[Restricted role can read]
 A --> L[Row lock admission]
 L --> D[Completed row excluded by RLS]
 D --> P[Replay denied: P0002]
 P --> Q[Unchanged evidence and accounting]
```

## Implementation and acceptance
1. Adjust only the disposable recovery regression and document the observed failure.
2. Preserve all prior negative and positive checks; explicitly assert SELECT visibility versus FOR UPDATE visibility and require exact replay denial.
3. Verify unchanged accounting, immutable observation and frozen spend in fresh exact-commit CI. Then advance to staff-output publication.

## UI and limitations
No application or UI change, no visible filenames, manual unchanged. CI pending for correction. Machine admission and provider binding remain synthetic; no full hosted role installation, real authentication, migration, provider operation, deployment or feature activation.