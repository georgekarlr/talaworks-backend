# 13D7X — remaining storage route integration

2026-12-09. Predecessor 13D7W a657ce4756402062888dba683f59a9329d0b4231. Source-only implementation in the existing production-target branch. No CI, routine tests, builds or live verification. Serving entrypoint unchanged.

## Goals, decisions and before/after

Before: hosted transfer composition denied all routes originally classified local, including small canonical mutations and page reads. After: one method-aware hosted admission classifier covers every existing exact storage route/method pair. Existing historical candidate classification remains available for compatibility; hosted construction explicitly requires distributed admission with no local fallback. No route expansion outside the existing storage inventory.

## General and specific logic

| Existing route family | Hosted admission |
| --- | --- |
| File intake control GET / form | Read |
| File intake control POST / draft creation / file commands | Write |
| Draft and submitted attachment pages / attachment status | Read |
| Attachment reservation creation / removal request | Write |
| Staff output page / released output page | Read |
| Staff output command / output reservation creation | Write |
| Applicant and staff transfer / multipart begin, part, finish, commit | Write (unchanged) |
| Authorized downloads / multipart status | Read (unchanged) |

The dual-method intake control is classified by method. Multipart status remains read despite POST. A removal request is a canonical write, not authorization to invoke physical cleanup. Cleanup retains its independent job and credential boundary. Existing bounded page validation, request framing, actor/session continuity, canonical permission checks and response projection remain unchanged. Unknown methods/paths cannot acquire a hosted lease. CORS preflight stays a no-effect local edge operation.

- [Route classification](../src/workers/storage-routes.ts) provides one hosted method-specific classifier. [Edge policy](../src/workers/storage-edge-policy.ts) uses it only when explicitly constructed in hosted mode and rejects absent distributed admission. No environment or public header selects mode.
- [Hosted transfer edge](../src/workers/hosted-transfer-edge.ts), [application bridge](../src/workers/hosted-application-bridge.ts), [broker](../src/workers/hosted-execution-broker.ts) and [execution ledger](../src/workers/execution-recovery-ledger.ts) use the same classifier. Local JSON operations now require exact lease, scoped broker transport and independently certified settlement. Existing non-success outcomes remain conservative; no new error-based release exception.
- Bind the normalized, validated query to the broker's keyed operation digest for page reads. Empty-query transfer digest remains unchanged. The ledger retains pathname and digest, not raw query or user payload; independent verifier still needs trusted exact query evidence. No ledger schema change.
- The existing legacy candidate remains unregistered; no capability publication, legacy unbounded submitted/output list or output management added. Existing attachment status is retained with existing response bound. No production registration or actual network call.

## Architecture

```mermaid
flowchart TD
 R[Exact existing storage route and method] --> C[Hosted admission classifier]
 C --> A[Read or write lease]
 A --> B[Transfer broker and exact query digest]
 B --> D[Private application bridge]
 D --> E[Existing canonical API and storage runtime]
 E --> F[Mandatory fenced transport]
 F -. independent proof .-> A
 J[Private cleanup job] --> K[Separate cleanup lease and broker]
```

## Cause and solution

The earlier edge protected only binary and multipart paths with distributed admission. Small writes can also change canonical state, and authenticated page reads still require scoped execution. Apply the same hosted method classification to edge admission, bridge, broker and durable ledger validation instead of adding new endpoints or weakening authorization. Keep historical candidate behavior intact, because it is not the hosted execution path.

## Implementation sequence

1. Add hosted method classifier and mandatory distributed mode (this increment).
2. Align edge, native bridge, broker and execution ledger validation; bind page queries (this increment).
3. Complete actual hosted fenced transport, durable intent/job evidence, independent witness and recovery. These remain hard activation prerequisites.
4. Implement private operator authorization and complete production composition with accurate capability discovery. Existing serving entrypoint remains unchanged until security boundary is complete.
5. Finish product and perform deferred testing in existing production target, fixing discovered bugs. Existing UI design, route/DTO behavior, hidden filenames and manual unchanged; update manual only on actual user-facing change.

All changes are untested source. Existing local guards may now constrain JSON/page traffic more than before; this is a conservative implementation decision, not measured performance. No deployment, migration, new credentials or resources, feature activation or live provider operation. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
