# 13D7Z — exclusive cross-store coordination and anchored witness

2026-12-09. Predecessor 13D7Y a97381ea175d24b1419fd20ce5b7d3ddecce3920. Production-target source implementation only; no CI, tests, builds, live verification or deployment.

## Goals, decisions and before/after

Before: private transport required a coordinator, while independent witness candidates covered admission, prepared journal and execution ledger only. After: non-expiring exclusive owner record and owner-scoped four-domain anchored persistence, including an actual coordinator implementation that checks the exact active lease, journal, ledger intent and dispatch gate. Source composition remains unregistered.

## General and specific logic

- [Exclusive owner](../src/workers/hosted-exclusive-owner.ts) uses a dedicated atomic persistence record, generation and unique owner ticket. Acquire only when empty; assert exact owner; release only after a complete successful owned callback. No timeout takeover, reset or automatic recovery. Missing/uncertain acknowledgments retain the owner and stop work.
- [Anchored persistence](../src/workers/hosted-anchored-persistence.ts) owns raw admission, journal, execution and dispatch ports. Each owner-scoped transaction computes a successor once, prepares the existing independent anchor/witness before writing, checks exact prior bytes, CAS-writes one record, reads all domains, advances witness and compares again. No-op reads do not advance witness. Include execution and dispatch hashes in a domain-separated execution digest envelope; requires fresh reviewed genesis, not migration or reinterpretation of earlier witness state.
- Keep the exclusive owner across a whole composed invocation, including provider dispatch. Coordinator checks real persisted journal alignment, active lease/fence, exact ledger revision/outstanding intent, gate scope/sequence, and mandatory private target authorization. Transport supplies exact request and signal to that authorization boundary. Recompare before action; require spent gate receipt afterwards with other domain bytes unchanged. Closure checks exact scope and records permanent gate closure, including expired lease. No evidence of actual provider cessation inferred.
- All raw stores and operational paths must be exclusively controlled by the owning composition, including previous deployments, cleanup and administrative restore. Owner/anchor need independently rollback-protected persistence. Seven distinct port objects are a configuration condition, not proof of independent failure domains. The private authorization callback must actually authenticate the caller and validate target/credential/job binding; not supplied here.
- This is a conservative one pre-provisioned scope composition, not the final multi-request Worker. Any failed transaction or callback poisons the invocation and retains its owner; even normal application failure can block subsequent work. In particular, uncertain operations may prevent the later quarantine/freeze writes until explicit recovery. No unsafe auto-release to improve availability. Dynamic per-lease provisioning, authenticated recovery and a safe owner-release protocol for definitively failed work remain unresolved.
- Scope and witness digests store no raw credentials, payload or original filenames. No public recovery or capability endpoint. Existing UI and user manual unchanged.

## Architecture

```mermaid
flowchart TD
 A[Trusted private invocation] --> O[Durable exclusive owner]
 O --> C[Owner-scoped coordinator]
 C --> V[Exact lease, intent and target checks]
 V --> T[Fenced transport and durable gate]
 O --> P[Anchored persistence]
 P --> D[Admission, journal, execution and dispatch records]
 P --> W[Monotonic witness]
 W --> X[Independent rollback-protected anchor]
 T -. independent terminal evidence required .-> R[Recovery verifier]
```

## Cause and solution

A per-call local gate cannot serialize external authority or witness changes. Keep a durable exclusive owner across all participating writes and outbound initiation; anchor each exact state transition, including the new dispatch gate. This is enforceable only within a correctly hosted exclusive boundary. Do not claim protection from nonparticipating writers or joint rollback, or claim remote cancellation from local response completion.

## Implementation sequence

1. Implement exclusive ownership and four-domain witness persistence (this increment).
2. Integrate exact dispatch and closure coordinator and private request authorization input (this increment).
3. Implement actual private operator/job and target authorization, independently administered owner/witness backing and scoped provisioning. Resolve dynamic ledger/gate lifecycle and failure recovery without resetting uncertain state.
4. Establish real operation-specific terminal evidence and release protection, compose final serving Worker only when enforceable. No SQL draft interlock removal or premature activation.
5. Finish product and defer testing/bug fixes until finished-product checkpoint in existing production target. Adapt existing UI, keep filenames hidden and change manual only when user-facing behavior changes.

No new infrastructure, secrets, migrations, provider mutations, feature activation or deployment. All source untested. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
