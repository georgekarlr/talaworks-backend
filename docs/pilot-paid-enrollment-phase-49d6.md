# Phase 49D.6 — paid quota enrollment and file allocation

## Baseline and goal
Backend 28be7c768f74a137e6e23e6f37cf48595665d5e5, CI 49542553747: both Node matrices 626/626, core SQL, exact hosted session/payment predicates, quota accounting and four observed-lock races passed. Worker run 49542553746 passed. No backup feature.

## Cause, decisions and before/after
Earlier accounting tests explicitly set synthetic enrollment state, bypassing the actual administrator guard. Add the exact data-only and file-mode enrollment routines and latest activation trigger from source through the existing extractor. Exercise them after sequential quota checks, in rollback-only branch, with the original D2 destination/plan table definitions, actual C2/C3/D1 tables and a minimal set of storage dependency tables. The guarded fixture creates a NOLOGIN superuser named postgres inside the disposable transaction to reproduce required session/current-user identity; no actual hosted grants or credentials. Real functions deny unpaid enrollment, user/non-admin enrollment, implicit activation, deactivation/mode change, data-only file allocation, unbound/overallocated file enrollment. Positive exact one-TB managed shared allocation and independent BYOS allowance without paid managed TB. Trigger denies overspend, preserves disabled allocations, denies foreign destination, enables valid paid work, allows disabling after expiry, rejects enablement/growth after expiry. Verify row and meter rollback and independently recompute core + destination charges. No price or application behavior change.

## Architecture
```mermaid
flowchart LR
 P[Matched synthetic paid term] --> E[Actual administrator enrollment guard]
 E --> D[Data-only policy]
 E --> F[File policy]
 F --> M[Shared managed allowance]
 F --> B[Independent BYOS allocation]
 M --> Q[Actual quota trigger]
 B --> Q
 Q --> A[Rollback and meter assertions]
```

## Implementation
1. Add --enrollment extractor and include data-only enrollment in catalog inventory (13 selected definitions; earlier verified 10 unchanged).
2. Reuse core sequential fixture, exact destination and plan DDL, restricted minimal dependency tables. Install real trigger and use private administrator identity only locally.
3. Run explicit denial and positive enrollment/allocation cases before rollback. Existing concurrency branch remains unchanged, prior assertions still run.
4. Run integrated backend CI; next test actual storage lifecycle accounting and admission against complete reviewed dependency sequence. Existing UI design and user manual unchanged.

## Limits
CI pending. Minimal binding/budget fixtures do not prove real provider provisioning, canonical attempt lifecycle, full ledger constraints or actual payment settlement. Existing full hosted migration sequence and exact target deployment acceptance remain outstanding. No hosted data, payment, storage, credential, feature gate or deployment changes.
