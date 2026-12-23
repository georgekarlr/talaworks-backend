# Phase 49D.16 — guarded removal replay correction (review only)

## Evidence and scope
Backend 38f4bdd63e26bc82e525f76f69cf5875abb3472e, [Backend CI 49560188950](https://github.com/georgekarlr/talaworks-backend/actions/runs/49560188950) all four jobs passed, [Workers 49560188987](https://github.com/georgekarlr/talaworks-backend/actions/runs/49560188987) passed. Read-only preflight identifies three corrected fixture bodies and two deliberately absent legacy definitions. Hosted project discovery still fails internally; no new live inspection, authorization or migration. 
   
## Cause, before/after and decisions
49D.11 corrected PL/pgSQL replay alias ambiguity in an isolated definition, but not in a transaction suitable for migration review. Generate the exact alias-only correction from immutable historical and reviewed files, refusing any further source difference. The transaction requires postgres context, singleton closed feature gates, no spent or unknown removal jobs, exact original body/signature, owner-only ACL and existing invoker/volatility/search path. It locks the gate and related tables and verifies the complete pg_proc row excluding prosrc, and unchanged gates after replacement. No deletion, new grants, gate changes, business RPC or physical provider I/O in generated migration. No automatic application.

| Before | After |
|---|---|
| Reviewed function only | Generated guarded review transaction |
| Source drift checked manually | Exact alias-only source check |
| No transactional baseline guard | Closed gates, locks, unresolved dispatch denial |
| Function metadata not tested around replacement | Full non-body catalog comparison |

```mermaid
flowchart LR
 A[Historical definition] --> G[Alias-only generator]
 B[Reviewed correction] --> G
 G --> C[Closed administrator and exact baseline]
 C --> D[Replace body only]
 D --> E[Verify identity metadata and unchanged gates]
 E --> F[Independent review; no auto apply]
```

## Implementation and verification
1. Generate SQL locally with `python3 scripts/generate-removal-replay-correction.py`; output is a review candidate, not an applied migration.
2. Run generated fixture check only in rollback-only pilot CI. Confirm open gates and already-corrected body rejected. Temporarily set original body in isolated savepoint, run exact guard, preserve OID and metadata, replay completed receipt without history or quota changes, roll back fixture changes.
3. Refresh hosted access, then run read-only preflight, current history, advisors and actual grant/gate comparison. Do not proceed if unknown or mismatched. Explicit separate migration authorization and review required. The identifier candidate remains independent and unapplied.
4. No UI, filename, user manual, deployment, feature activation or historical source changes. CI pending. Guard is deliberately conservative; it is not full-schema proof and cannot establish absence of concurrent administrative DDL or real provider activity. A maintenance window and separate migration review remain required.