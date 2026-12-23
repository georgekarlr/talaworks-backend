# 13D9A — production architecture decision record

2026-12-10. Predecessor 13D8F f838d417896427c1d7a0ef85632f4b67a711fed7.

**Decision status: proposed scope decision, activation blocked.** This is a source/design checkpoint, not evidence of live provider configuration or an acceptance override. No CI, tests, builds, deployment, live account inspection or provider mutations. No additional infrastructure selected.

## Goals and constraints

Complete the existing online-only TalaWorks product using Cloudflare Pages/Workers, the existing Supabase project and private Backblaze B2. No new paid service, VPS, environment, Google Drive, public recovery endpoint or filename exposure. Preserve existing authentication, purpose-separated credentials, canonical authorization, exact generation integrity and capacity accounting. Defer finished-product testing as requested. Retain production deny boundary until enforceable design and implementation are complete.

## Specific cause

13D7–13D8 implemented extensive local candidate controls, but the strict 13D6L acceptance contract additionally requires independently proven termination of every potentially accepted remote call and independent rollback protection across all operational stores. These are external guarantees, not properties a local coordinator, JWT receipt, timestamp or success response can create. Further local interfaces will not satisfy them.

## Public provider contract findings

Public documentation consulted; no live environment accessed.

- Cloudflare SQLite Durable Objects provide transactional object-local storage and output gates. Point-in-time restore is supported. These features help durable intent and coordination, but do not establish a non-restorable independent witness or a transaction spanning a remote B2 write. A global exclusive owner across all external I/O also creates a throughput and availability bottleneck. [SQLite storage](https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/), [Durable Object rules](https://developers.cloudflare.com/durable-objects/best-practices/rules-of-durable-objects/).
- Supabase database backups are distinct from physical B2 objects; Free projects are advised to maintain off-site logical backups. Paid PITR is not selected. PostgreSQL transactions can enforce canonical publication, attempt/actor/revision constraints and idempotent RPC receipts in the same database, not prove external B2 termination or independently detect restoration of every participating state. [Backups](https://supabase.com/docs/guides/platform/backups).
- B2 uploads create new file versions, so repeating a name is not an exactly-once guarantee. Finished large files have a specific file ID, and positive file-info evidence may establish an exact observed generation, but absence does not establish cessation. The documented APIs reviewed do not supply a general terminal-status/fencing guarantee for every arbitrary ambiguous upload, part or mutation. [File versions](https://www.backblaze.com/docs/cloud-storage-file-versions), [Upload](https://www.backblaze.com/apidocs/b2-upload-file), [Finish](https://www.backblaze.com/apidocs/b2-finish-large-file), [File info](https://www.backblaze.com/apidocs/b2-get-file-info).
- B2 Object Lock compliance retention can preserve a particular version for a defined period. That is not by itself a linearizable monotonic head, cross-store atomic commit or guarantee against divergent later writes. Locking application data could conflict with deletion and storage cost requirements; no lock/bucket/key change is authorized. [Object Lock](https://www.backblaze.com/docs/cloud-storage-object-lock).

This is not a universal impossibility proof for all provider contracts or account options. It establishes that the reviewed documented primitives are insufficient to claim the current full acceptance contract.

## Options and recommended decision

| Option | Benefit | Cost / limitation | Disposition |
|---|---|---|---|
| A — retain strict all-path terminal evidence and independent rollback anchor | Maintains original strongest contract | Requires independently administered backing and actual operation-specific provider guarantees not established by current architecture; even extra paid infrastructure alone does not solve remote cessation | Current default; storage remains disabled |
| B — revised canonical publication and bounded uncertainty contract | Uses existing providers, isolates ambiguous storage effects, permits ordinary successful work after independent canonical checks instead of requiring universal remote cessation | Requires explicitly approved threat model, SQL/API redesign, per-attempt isolation, conservative storage/quota holds and controlled restore; unknown work may remain quarantined indefinitely, no unconditional reclamation | Recommended proposal, not approved or activated |
| C — finish API-only subset | Keeps existing functionality and avoids unsafe storage | Omits attachment transfer/download/cleanup requirements; cannot call full product complete | Only if user explicitly narrows product scope |

Option B does NOT relax authorization or byte/generation integrity, permit retries of unknown provider writes, infer absence from timeout, or permit an unbounded resource leak. It changes the availability/recovery contract: prove exact canonical publication and isolation, not universal remote cessation for every successful operation. Preserve conservative evidence requirements for any destructive cleanup and capacity release. Do not claim zero orphan bytes or immunity to coordinated administrator rollback. No option is silently selected by source code.

## Proposed architecture (B, conditional)

```mermaid
flowchart TD
 U[Existing Pages UI] --> W[Existing API Worker]
 W --> D[Canonical Supabase authorization and attempt ledger]
 D --> I[Immutable attempt and reserved capacity]
 I --> B[Private B2 exact object generation]
 B --> H[Bounded generation readback and hash]
 H --> C[Atomic canonical publication CAS]
 C --> U
 I -->|Unknown outcome| Q[Durable isolated uncertainty and retained quota]
 Q --> R[Private positive-evidence reconciliation]
 R -->|Only independently justified| D
 Q -->|No sufficient evidence| S[Retain hold; bounded admission stops]
```

## General logic and specific implementation proposal

1. Establish one canonical durable per-attempt reservation/intent in PostgreSQL before any provider mutation; tie it to principal/session, submission/slot/revision, destination fingerprint, private random object/attempt IDs, length and digest. Transactionally compare active state and record one-use dispatch permission; make duplicate intent return prior receipt, never reissue an ambiguous provider operation. Design a persistent crash boundary; a local transaction is not a remote fence.
2. Use distinct physical object identity per attempt and never reuse uncertain object names/generations or multipart targets. Keep existing restricted adapter and provider key constraints; never expose provider paths or original names. Enforce identity and authorization in SQL as well as Worker. Audit every old route/credential path and reject unbound callers. Existing candidate claim/recordStored/commitVerified flow is a useful starting point, not proof the new constraints already exist.
3. On known successful upload, record the exact file ID under the exact attempt, verify readback length/hash/MIME, then perform atomic canonical commit with actor, revision, attempt and destination CAS plus durable receipt. Only canonical committed exact generation is downloadable; reauthorize access. Late unrelated provider versions cannot be made visible by selecting latest name.
4. On unconfirmed result, never auto-repeat mutation or mark success. Preserve uncertain attempt and full associated quota; enforce hard per-destination and global uncertainty budgets atomically before more work. Distinguish request concurrency from storage capacity. Only allow new distinct attempts when all accounting/overlap constraints are proven; never reuse reserved bytes or reset old fence on expiration.
5. Multipart: exact session/part attempt and recorded provider ID; no retry after unknown start/part/finish; freeze affected session, read positive exact evidence, compare canonical state; never publish a generation without complete verified geometry and hash. Explicitly prove invariants for late parts/finish, and bound orphan/incomplete accounting. Unknown writes stay held.
6. Cleanup: independent narrow cleanup identity, private exact approved target; no bulk/name-only deletes, no destructive cleanup based on list absence alone, no releasing uncertain quota merely because no object is currently listed. Use independently defensible terminal evidence for release; if unavailable, retain hold. Existing exact-generation cleanup and positive multipart recovery remain candidates.
7. Replace global in-memory receipt pair dependency with canonical per-attempt receipts and partitioned durable evidence retention; retain unknown records, no expiry-based recycling. Define independently administered restore controls and restricted operator approval; on suspected restore disable writes and cleanup, reconcile from preserved authoritative evidence before reactivation. Explicitly scope residual correlated-administrator-rollback risk; do not claim it is solved by two stores or Object Lock alone.
8. Preserve existing UI and filenames-hidden behavior. Use current attachment page, pending/unconfirmed status and existing capability contract; no new layout planned. Only when actual workflow changes, update manual with truthful uncertainty and retry guidance, without exposing internals.
9. Implement only after revised acceptance contract is approved. Order: canonical invariant/state schema and rollback plan, exact narrow machine grants/issuer, per-attempt SQL and HTTP adapters, provider isolation/accounting, private recovery, capability/serving registration, then final product test and bug fix stage. No SQL interlock removal until actual prerequisites are met.

## Before and after

Before: strict universal terminal-evidence contract and global anchored owner candidate, unavailable for serving. After this checkpoint: explicit architecture alternatives, documented provider limitations and a concrete proposed path to a bounded product using existing providers. No source behavior changes. Existing 13D8F production denial remains effective in source; no deployment. No manual change.

## Next decision

Approve B's revised availability/recovery contract, retain A with storage blocked while obtaining genuine independent guarantees, or explicitly narrow product to C. Do not continue adding local proof wrappers as if they resolve the external dependency. No activation or final testing until chosen design is implemented and prerequisites actually exist.
