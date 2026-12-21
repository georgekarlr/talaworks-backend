# 13D9H — canonical serving integration and production cutover prerequisites

2026-12-10. Predecessor 13D9G 27d4eca495954f416e4f2c52dd5fc64cc1f4665b. Source only. No Google Drive, CI, tests, builds, live verification, SQL execution, deployment or additional infrastructure.

## Goals and decisions

Before: v2 single/multipart and private recovery candidates separate from the existing HTTP application; strict v1 hosted candidate retained separately. After: unregistered v2 storage runtime and serving selector using existing exact route/framing/admission/application/response boundaries, ordinary canonical domain operations, and v2-only provider mutation composition. Existing production compatibility entrypoint unchanged, storage still disabled. No user-facing workflow activated.

## General and specific logic

- Adapt existing HTTP application design and exact contract. Canonical runtime reuses existing reservation, file lifecycle, staff and released page RPCs and exact-generation download authorization; restricted old client denies claim, record, commit and all legacy multipart/cleanup paths. Read-only provider adapter allows authorization, bucket privacy check and download by exact generation, never writes. Single/multipart mutation use only v2 composition. No fallback to legacy mutation path.
- Existing owned-body collectors are handed off through one-use server-only consumers. Single staff request has only draft revision in existing HTTP contract: SQL derives canonical case revision under existing domain locks, returns it, client validates and pins it. Applicant and multipart continue requiring exact supplied case revision. No new UI headers, filename or manual changes.
- Isolated candidate requires supplied trusted deployment-wide request admission, live actor verification, exact route and lease scope, bounded response collection and private per-request bridge; no synthetic admission, permissive default or production entrypoint registration. Identity bridge has fixed ordinary user RPC allowlist and no B2/machine credential path. Existing machine/provider adapters maintain fixed scoped transports. Actual distributed admission compatible with Option B and resource ceilings is NOT implemented by this composition; existing strict lifecycle remains unaccepted for hosted production. Must enforce lease/response lifetime across all I/O including machine/provider calls; current candidate relies on host and adapter deadlines. Existing review flags are configuration gates only, not proof. Candidate selector reuses existing candidate capability projection; cannot be mounted until real activation conditions established. Production capabilities remain storage=false.
- Inert cutover SQL enumerates exact old external machine mutation RPC names from source, revokes execution from old roles, ordinary roles and machine roles, checks effective grants during a future reviewed migration. Retain existing ordinary reservation/read/domain commands. This draft is NOT a complete legacy exclusion: old direct TLS SQL login sessions, lower-level SECURITY DEFINER entrypoints, inherited ACLs, private wrapper aliases, older Worker versions and provider credentials require complete inventory and actual retirement. No grant, ownership change, live session termination or credential rotation.
- Remaining prerequisites: actual purpose-specific Auth machine issuance and live operator role/approval service; private evidence backing/terminal proof for destructive release; consolidated canonical migration, schema/role ownership and narrow ACLs; complete old-writer/credential fencing and historic object inventory; actual configured global/destination budgets, scalable retained evidence/receipts and restore controls; deployment-wide bounded request admission, resource evaluation, interrupted-operation recovery. No new paid service selected; if an independent terminal proof cannot be obtained, destructive release must remain unavailable. Existing 13D8F production denial remains unchanged. Source untested, no claimed operational readiness.

## Architecture

```mermaid
flowchart TD
 U[Existing Pages UI] --> E[Exact storage edge and admission]
 E --> B[Existing private application bridge]
 B --> R[Canonical v2 storage runtime]
 R --> L[Existing bounded domain and read RPCs]
 R --> S[Canonical single and multipart spend/observe/publish]
 S --> P[Scoped private B2 mutations]
 L --> D[Exact-generation download]
 O[Private approved cleanup candidate] --> T[Independent terminal evidence required]
 T --> C[Exact cleanup and canonical release]
 X[Existing production API entrypoint] -. storage still denied .-> E
```

## Cause and solution

Separate candidate modules do not make the existing application usable, and reusing the old write runtime would bypass the canonical ledger. Adapt the current application boundary with an explicit v2 mutation-only runtime and deny obsolete external mutation access in the reviewed cutover design.

## Implementation sequence

1. Integrate shared existing HTTP contracts with canonical single/multipart composition and read-only provider side (this increment).
2. Add private unregistered serving selector with required deployment admission and exact actor/route checks (this increment).
3. Draft explicit legacy external RPC cutover inventory (this increment).
4. Complete interrupted-operation receipt/recovery, correct source integration gaps, consolidate database migration with exact owner/ACL assignment, establish real admission/identity/evidence and restore/capacity prerequisites, then register production only when enforceable. No simulated issuer or forced activation.
5. Finished-product testing and bug fixes at requested final checkpoint. Preserve existing UI; update manual only for changed user functionality.

No production registration, database application, credentials, provider operations, deployment or tests performed. Candidate source and draft SQL remain unverified. This increment does not resolve the actual external guarantees or make the product complete.
