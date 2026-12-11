# 13D9F — multipart canonical integration

2026-12-10. Predecessor 13D9E 31e6a07e6c0f7666a714e1f7c8b9f6f9cad41acb. Source-only, no CI, tests, builds, live verification, database execution or deployment.

## Goals, decisions and before/after

Before: single-transfer candidate and multipart provider primitives; no v2 persistent multipart work projection or publication. After: unregistered multipart service matching existing begin/status/part/finish/commit shape, shared fixed machine RPC transport, and inert SQL extension. Keep 10 MiB transfer ceiling, current deterministic geometry, exact generation integrity, private object identifiers and redacted progress/receipt. No Google Drive, new infrastructure or UI changes.

## General and specific logic

- v2 attempt ID doubles as opaque multipart application session and provider metadata identity. Do not allocate legacy multipart session rows or mix legacy writers. Fresh request reads private canonical work under global budget lock, live actor/session, existing multipart and domain gates, exact original reservation, revisions, destination binding and claim state. Progress exposes only existing geometry/state/counts; private work includes provider identity and ordered acknowledged part intents. Missing/expired/published scope fails closed. Lost begin response without session ID is not automatically recovered.
- Start consumes one durable permission. Part sequence and exact geometry/hash must match next canonical operation; an identical acknowledged prior part returns read-only progress. Unknown/spent unacknowledged operations deny subsequent mutation. Finish binds exact stored provider ID and complete ordered positive part intent array in the same spend transaction. Single-transfer spend wrapper rejects multipart. SQL still trusts authorized machine observation and provider adapter; no proof of remote terminal execution.
- Positive start/part evidence advances v2 ledger. Finish atomically records canonical stored generation and v2 evidence. Commit is separate request, using a fresh canonical stored-work projection for read-only exact-generation SHA-256/length verification; provider adapter read-only continuation disallows all mutations. Final canonical commit and publication receipt release only extra admission hold, not physical reservation bytes. Lost commit acknowledgment is unconfirmed, no automatic reupload/recommit.
- Shared machine client fixed v2 transfer RPC inventory only; existing legacy client unchanged. All SQL drafts remain interlocked with rollback and explicit application-role revocations, no actual role grants or ownership, no production registration. New private RPCs require actual reviewed machine identity and writer/credential cutover; raw stores not exposed. No new storage service, cleanup, unknown positive-evidence reconciliation, expiry release, receipt replay or restart recovery of lost begin. No owned-body optimization for multipart candidate; existing HTTP handler can use normal uploadPart shape, extra defensive copies require resource evaluation.

## Architecture

```mermaid
flowchart TD
 A[Canonical attempt claim] --> S[Start spend and provider ID]
 S --> P[Canonical part work and single-use part]
 P -->|All parts acknowledged| F[Exact ordered finish spend]
 F --> G[Stored generation and canonical marker]
 G --> R[Separate request: generation readback]
 R --> C[Authorized canonical publication]
 C --> H[Extra hold released, physical charge retained]
 S -->|Unknown| U[Retain unresolved work]
 P -->|Unknown| U
 F -->|Unknown| U
```

## Cause and solution

Multipart calls span requests and cannot rely on an isolate's previous memory. Reconstruct work from the canonical attempt ledger, bind provider and full part sequence at durable spend, distinguish acknowledged provider finish from publication, and retain any uncertain operation without retransmission.

## Implementation sequence

1. Shared fixed v2 machine client and exact provider intent fields (this increment).
2. Canonical work, multipart spend, observation and publication SQL; independent request service (this increment).
3. Private reconciliation/cleanup with exact approved targets, positive evidence, no capacity release on absence alone. Address lost begin/commit and retention/restore controls.
4. Complete actual role/ACL/issuer requirements and legacy cutover, then production registration with same UI. Update manual only if user workflow changes.
5. Finished-product testing and bug fixing.

Untested, inactive candidates. No proof of SQL compatibility, real provider behavior, deployment or capacity headroom. Actual canonical host prerequisites and legacy-path exclusion remain blockers.
