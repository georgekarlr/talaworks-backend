# 13D13 — initial storage destination and capacity provisioning

2026-12-10. Predecessor 8985be869547fd67863daec6685368d5308676b8. Source-only. Production catalog discovery was limited to the destination/budget/binding schemas and existing guards. No provider operation, actual seed, migration, credential, purchase, activation or deployment.

## Goals and decisions / before and after

Before: empty capacity tables and an immutable destination binding schema, but no single credential-free way to prepare matching registration and budget inputs. After: composable offline planner and CLI that use the existing runtime fingerprint function and generate one atomic initial-registration SQL block. Existing managed and BYOS schemas are retained, existing UI design and filename privacy unchanged. This is initial registration only, not an upload readiness check or a procedure for an already-used namespace. No new UI or user manual change.

## General and specific logic

The deployed attachment_destinations table requires the exact organization/group FK, label, mode, quota, disabled status and NULL verified_at at insertion. The separate managed_destination_bindings and byos_destination_bindings tables require provider b2_native_v4, the credential-independent 64-hex fingerprint and a disabled destination; bindings are immutable. Existing runtime registration also requires enabled, verified_at and the appropriate binding (and byos_enabled for BYOS). The planner leaves both enabled and verified_at inactive. It does not create groups or change feature gates. Never bind an unknown or previously used physical namespace.

Inputs are exact JSON keys projectRef, globalBudget and destinations. The projectRef must be the existing approved Supabase project, not guessed; it is a routing hint and SQL does not independently identify the hosted project. GlobalBudget and each destination budget use maxHeldAttempts and maxHeldBytes. Actual installed constraints: 1–1024 held attempts, 1–10,737,418,240 held bytes per budget. Destination quota is integer bytes 1–9,007,199,254,740,991. These are schema limits, not recommendations, actual free allowances or purchased capacity. Require each destination budget not to exceed global limits or its own physical quota. Global sums are enforced independently at admission; no implied aggregate purchased quota. Each destination has exact destinationId, orgId, groupId, mode, label, accountId, bucketId, prefix, quotaBytes and budget. Use existing authorized group and new approved destination UUID, real private bucket and exact namespace prefix. Reject unknown input keys, malformed identities, duplicate destinations and unsafe SQL interpolation. Do not include keyId, applicationKey, Auth password, service-role key or other secrets. The plan only returns redacted manifest and administrative SQL, not the underlying provider credential.

One atomic DO block locks relevant relations and refuses preexisting destination, binding, budget, registry, retention, reservation, attempt, dispatch and job rows; checks all feature gates off and no authenticator machine membership or legacy logins; verifies group scope; inserts global budget, disabled/unverified destination, corresponding immutable fingerprint and destination budget. Does not seed policy acknowledgment or enable retention, cleanup, storage, identities or any external execute grant. No UPDATE, UPSERT, DELETE, fake evidence timestamp or capacity release. Stop on ambiguous migration acknowledgment; no blind retries. The actual physical fingerprint is determined by the existing destinationFingerprint implementation; independently verify actual B2 private bucket, exclusive scoped key and prefix, historical versions and unfinished uploads before any immutable binding is inserted. Database emptiness is not proof of provider emptiness.

The existing canonical quota function charges both unreleased applicant/output reservations, and v2 budgets count unpublished/uncleaned attempts. The generated caps are owner choices only; they do not establish resource fit, available disk, B2 plan, retention feasibility or safe concurrent activity. Retained mode requires explicit separate acceptance of indefinite charge and unavailable destructive cleanup.

## Architecture

```mermaid
flowchart TD
 O[Owner-selected group, physical scope and budgets] --> P[Credential-free offline planner]
 P --> F[Existing runtime fingerprint]
 P --> S[Atomic initial registration SQL]
 F --> S
 S --> D[Disabled destination and immutable binding]
 S --> B[Global and destination budgets]
 D -. explicit provider evidence still required .-> A[Future activation]
 B -. retained policy still disabled .-> A
```

## Specific cause and solution

Configuration could diverge between the physical namespace fingerprint, canonical destination and budgets. Generate these from one exact input and reuse runtime hashing, without guessing actual settings or automatically trusting provider state. The historical BYOS inspector requires a destructive cleanup-capable key; do not use it as acceptance evidence for this retention-only path. A separate non-destructive administrative provider inventory and secure credential handoff are still required.

## Implementation sequence

1. Prepare planner and CLI against current production schema (this increment).
2. Obtain explicit approved destination scope and budget choices, actual provider inventory and exclusive key evidence, resource/restore controls and acceptance of retained-capacity limitations. The current connected apps do not establish Backblaze inventory or secure key provisioning. Do not invent missing inputs.
3. Owner invokes Node 22.18+ with the exact non-secret JSON input on stdin for scripts/plan-canonical-destination-provisioning.ts, reviews the plan, then submits the SQL through the approved Supabase migration surface only after provider scope and actual project established. No script invocation or SQL execution in this increment.
4. Resolve actual Auth account/hook, private admission object allocation/seed, provider credentials and production serving boundary before activation. Enable only approved destination/retention capabilities, adapt existing UI and manual to actual workflow. Finished-product testing and fixes at requested checkpoint.

No Google Drive, CI, builds, tests, post-implementation verification, production SQL writes or infrastructure creation. Not operational configuration or finished product.
