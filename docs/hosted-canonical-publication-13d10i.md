# 13D10I — inactive canonical publication and receipt continuity

2026-12-10. Predecessor 20dd8a1186783019d48dc678bf94818ebf0acd12. Production migration acknowledged successful. No post-migration verification.

## Goals, decisions and before/after

Before: installed capacity/claim/spend, incomplete observation/publication/receipt paths. After: ten internal invokers, ten private owner wrappers, ten public invoker definitions. Canonical applicant commit uses one timestamp for attachment and attempt. No external execution, issuer, budget seeds, registry subjects, storage gates, recovery or provider I/O. No business data, UI or manual changes.

## General and specific logic

Exact slot/object/reservation/destination, one-use operation, generation, acknowledged parts, original actor/session, current revisions and staff author checked. Observation updates canonical stored state and durable evidence atomically, but trusted-machine evidence is not independent terminal proof. Unknown effects remain held. Multipart discovery returns redacted progress and receipt continuity never authorizes redispatch. Receipt replay checks current domain authorization and committed canonical state, exact timestamp/slot and original redacted receipt. Canonical commit body and ACL pinned; only timestamp equality changed. Publication releases extra attempt admission hold, not reservation bytes.

All private wrappers save/restore singular/plural/sub, manifest and original machine context; verify before binding. Narrow column reads and canonical row-lock grants with WITH CHECK(false); publication permits only final receipt fields, frozen/cleaned/already published rows remain protected. Temporary installer SET/CREATE revoked. Atomic preconditions/invariants, not post-install verification. Source assembly anchor error and first SQL submission receipt conditional parser error corrected; second migration acknowledged.

## Architecture

```mermaid
flowchart TD
 A[Durable spend] --> B[Positive evidence]
 B --> C[Canonical stored state]
 C --> D[Live actor and exact readback]
 D --> E[Canonical commit and receipt]
 E --> F[Read-only original scope replay]
 A -. uncertainty .-> U[Retained hold]
```

## Cause and solution

Missing exact canonical publication and receipt continuity, mismatched commit timestamps, and publication policy prevented completion. Install inactive fixed wrappers and scope checks; no unsupported destructive cleanup or automatic retry. Preserve existing UI design and filename privacy.

## Implementation sequence

1. Install observation, work/discovery, publication and receipt functions (this increment).
2. Reconcile transport allowlists, legacy writer exclusion, cleanup availability and inspection-only recovery. Resolve actual Auth issuance and hook session visibility without weakening safeguards.
3. Provision private durable admission, configure budgets/destinations and restore controls, retire legacy credentials and establish provider inventory before activation.
4. Finished-product testing and bug fixes at requested checkpoint.

Migration: `talaworks_13d10i_inactive_publication_and_receipts`. Exact accepted SQL: [sql/hosted-canonical-publication-13d10i.sql](sql/hosted-canonical-publication-13d10i.sql). No Google Drive, CI, tests, builds, post-install verification, credential changes, deployment or new hosting infrastructure. No claim of runtime correctness or production readiness.
