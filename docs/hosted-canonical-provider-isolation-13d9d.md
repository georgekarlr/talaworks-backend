# 13D9D — immutable provider attempt isolation

2026-12-10. Predecessor 13D9C 89b5cbe335e3fb8967a97a9a5ee3d24b100c023f. Source-only, no CI, tests, builds, live verification, database execution or deployment.

## Goals and decisions

Continue Option B within existing Cloudflare/Supabase/private B2. Reuse existing exact bucket/prefix, credential and generation adapters. No raw provider access from the UI, names, retries of unknown mutations, new infrastructure, Google Drive or automatic capacity release. Retain current production denial.

## Before and after

Before: canonical attempt/dispatch and capacity SQL drafts, existing B2 adapters callable by private orchestration, no v2 adapter connecting spend to actual mutation. After: composable single-operation provider boundary, canonical operation/observation contracts, exact scoped mutation checks, exact-generation readback for an acknowledged observation, and inert cross-reservation identity registry draft. No production route or actual SQL/HTTP port implementation.

## General and specific logic

- Pin exact server-constructed claim, actor/session, submission/draft/case/revision, destination mode/fingerprint, expected length/hash/MIME, expiry and deterministic multipart geometry. Derive actual fingerprint from reviewed B2 config, reuse reservation object UUID as unique physical attempt identity. One reservation/attempt; do not generate a second object for an uncertain attempt. No user-provided names or raw credentials in digests.
- Per-operation HMAC intent includes pinned scope, sequence, action, exact provider ID, part geometry/checksums, body hash and ordered finish intent list. Generate distinct operation UUID; require canonical port's acknowledged true spend before any provider preparation/mutation. False/throw/lost ack denies dispatch. One mutation per instance, no raw store returned. SQL must independently bind actor and exact operation sequence and provider references (including stored provider ID and all part hashes); the 13D9B/C draft still needs the corresponding exact provider-reference/finish-intent checks and private HTTP wrappers.
- Existing B2 adapter validates actual account/bucket/prefix, private bucket and provider-issued origins/credentials. Additional scoped HTTP only admits explicit preparation/read calls and one selected mutation, checking actual target, payload hashes, headers, exact multipart provider ID/metadata and finish digest array. No delete/cancel/unknown mutation or generic proxy. Read/preparation checks rely on trusted existing adapter construction. Host must prevent other raw fetch/credential paths and enforce no automatic transport retries. This is not remote fencing.
- Positive exact provider response projected to keyed result digest plus provider ID; durable observation must return true before operation result is exposed. On failed provider or observation attempt, mark unknown once if possible; a lost marker leaves durable spent intent unresolved. Never repeat provider mutation. Positive evidence may be recorded after cancellation; no publication or capacity release. Readback only the exact generation positively observed and recorded in the same instance, verify length and full SHA-256, declared MIME policy metadata only. No scanner or safety claim.
- Inert SQL object registry covers both canonical reservation families, including released rows; collisions abort. Access-exclusive migration locks and insert/update triggers reserve unique object identity and prevent changes to object/reservation/destination identity. Composite FK binds v2 attempt to exact registry row. Historical deleted rows and independent physical provider state are not covered; all legacy writers/credentials and existing inventory must be reviewed before cutover. Trigger owner and grants pending. No lock/trigger installation or actual migration.
- Single/multipart provider operations included as reusable primitives, not full application integration. Multipart v2 attempt ID used for B2 metadata, not legacy session ID; must not mix workflows. Provider ID/part intents supplied only from future canonical private work projection. Existing 10 MiB bound unchanged; additional defensive buffers may increase memory usage. Need final resource evaluation. No user-facing changes, existing UI/manual retained.

## Architecture

```mermaid
flowchart TD
 R[Canonical reservation and object registry] --> A[Private attempt scope]
 A --> S[Durable one-use spend]
 S --> M[Scoped exact B2 mutation]
 M -->|Known generation or part| O[Durable positive observation]
 M -->|Unknown or lost ack| U[Retain spent intent and quota]
 O --> H[Exact generation readback and hash]
 H --> P[Future canonical publication]
```

## Cause and solution

A B2 name alone is not an immutable generation or idempotency guarantee. Bind unique object identity across reservation families, spend one exact operation before remote I/O, preserve exact file ID/part evidence and refuse repeated ambiguous writes. Read by exact generation instead of latest name.

## Implementation sequence

1. Add shared one-operation scoped provider adapter and immutable receipt/intent binding (this increment).
2. Add inert cross-reservation identity registry and cutover prerequisites (this increment).
3. Integrate canonical private HTTP machine ports, exact SQL observation and single-transfer publication with retained physical charge and separate admission-hold release; no exposed legacy paths.
4. Integrate multipart work projection, exact provider and ordered part evidence, commit and private positive reconciliation; retain uncertainty where proof unavailable.
5. Complete actual role/ACL/credential requirements, reviewed budget and restore controls, then production registration; existing UI/hidden filenames; manual only on changed user functionality.
6. Finished-product testing and fix discovered bugs.

Untested candidate source. No production activation, provider operations, credentials, deployment, migration execution or additional infrastructure. Actual canonical port and external legacy-path exclusion are hard blockers.
