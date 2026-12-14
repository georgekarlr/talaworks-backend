# D3 release readiness — phase 8: credential lineage review model

## Goals and decisions
Continue from b2f3bd307aae8a7414b4bf2dd7925c20a921312a. Define an immutable, pure namespace-level credential lineage replay model. No credential storage, real authority, issuance, provider transport, database migration, signing, or activation. Choose a conservative namespace-wide barrier for review rather than assuming one object fence excludes all reusable credentials. This is deliberately broader than object cleanup and must not become a live namespace shutdown without operational review.

## Specific cause / before and after
The phase 7 adapter inventory distinguishes account credentials and reusable upload tokens from exact object mutations. The earlier object journal does not represent a bucket token reaching multiple objects, a multipart token's exact session, or previous key generations. Rotation alone does not prove previously issued credentials unusable. The new model records immutable root key references, account authorization, bucket/part token issuance and descendant writer records. Unknown issuance stays outstanding after retirement/rotation or barrier. Parent closure requires child closure; explicit outcome/drainage references are required, plus token inventory and unusability for issuance records. Never-dispatched retirement requires separate revocation and dispatch-exclusion references. No evidence is authenticated by this module.

| Concern | Before | Review model |
|---|---|---|
| Namespace identity | Adapter classification | One externally resolved namespace digest independent of key generation |
| Credential lineage | Untracked cross-object relationships | Root, account, bucket/part token, writer parent relationships |
| Rotation | Implicit configuration change | Old key records retained and descendants held |
| Multipart | Session obligation | Exact object, physical and session digest matching |
| Unknown issuance | Generic uncertainty | Separate admitted/dispatched/uncertain/issued states |
| Barrier | Object fence | Namespace-wide closing barrier, no new roots/admissions/dispatch |
| Evidence | References only | Exact lifecycle reference shapes, still unverified |

## Architecture
```mermaid
flowchart LR
 N[Stable namespace] --> K[Root key references]
 K --> A[Account authorization records]
 A --> B[Bucket token records]
 A --> P[Multipart token records]
 A --> W[Direct account-authorized mutations]
 B --> O[Cross-object upload descendants]
 P --> S[Exact multipart descendants]
 N --> F[Review-only namespace barrier]
 F --> D[Outstanding lineage review]
 W --> D
 O --> D
 S --> D
```

## General and specific logic
- Exact event field inventories, immutable records, contiguous sequence, namespace digest and epoch; 4096-event bounded replay. Record IDs unique within the journal, parent must preexist and be of the exact required kind. Model nine issuance/mutation names and five credential roles from the adapter audit; this is not a transport allowlist. Read-only requests are not tracked by this model, but issuance of inspection/diagnostic account credentials is still included conservatively. Surface-specific and cleanup-spend restrictions must remain separate. No raw keys/tokens/URLs, account coordinates, expiry-based closure, or reopening.
- Stable namespace digest and keyRef are externally established references, not canonical provider identity proof. Provider namespace overlap, key aliasing, historical roots, credentials with wider reach and all external writers require authoritative inventory and independent evidence. Cross-object writer records bind object ID and physical digest; reject conflicting pairs. Multipart session digest binds to one object, and part descendants must match exact parent session/object. Actual provider session lineage, operation/global ID uniqueness, object journal joins and session ownership remain external.
- Root retirement is an explicit reference and stops modeled new issuance/use; it does not close descendants or establish provider revocation. Rotation registers a new root only before barrier; old roots and pending descendants survive replay. Barrier advances epoch, denies root registration/admission/dispatch, permits late issuance observations and positive structural closure references. Even an empty journal with zero active roots/records returns review-only, not coverage or quiescence.
- Closure requires explicit outcome, drain, and for tokens inventory/unusability references; parents cannot close with unresolved children. Admitted permits can be marked never-dispatched only with explicit revocation/exclusion references. An issued token is not closed by one successful upload. Full history carries all references; snapshot stores only the latest reference and is not an authority input.
- Conservative whole-namespace barrier is a review design, with potentially broad service impact. No D3 cleanup exception, barrier reopening, quota settlement or confirm-fenced transition exists in this model. Actual issuer cannot treat activeKeys/outstanding counts or syntactically valid digests as proof. The exact cleanup lane must be reviewed separately; no operational cleanup permit exists here.

## Step-by-step next implementation
1. Reconcile namespace overlap/alias and stable key reference identity against actual credential custody and provider contracts. Resolve root scope across destinations and key generations; unknown wider credentials block coverage.
2. Define persistent namespace/lineage records and immutable event history plus globally unique identities and authoritative joins to the object and multipart journals. Reconcile operation inventory against all deployed paths and exact approval/spend lane; integrate quota/retention accounting without changing completion reserve.
3. Review atomic lock ordering with the existing shared budget lock, canonical namespace/registry rows, object scope and operation rows; prevent credential issuance/rotation races with object fencing. Require all credentials and descendants potentially reaching the object to be included. Namespace-level review is intentionally coarse; finer per-object exclusion requires independently demonstrated credential restrictions, not a convenience flag.
4. Prepare separate synthetic transaction cases for rotation, late issuance, alias overlap, descendant drainage, concurrent namespace barrier vs dispatch and rollback. Run phases 3 and 5 and new tests on isolated PostgreSQL 16. Do not allow raw HTTP fallback or integrate live provider code until authenticated evidence, complete topology and durability are established.
5. Only after real operational proof, independently review the issuer, exact cleanup lane and provider behavior. BYOS remains denied when external writer exclusion cannot be demonstrated.

## Actual verification
Executed eight new isolated Node 22.16.0 tests: 8 passed, 0 failed. Standalone strict TypeScript 5.8.3 no-emit check passed. Local Git blob hashes: model 3c2250a2fe5e1832360f9f201eac41cacf10add2 and test 30de6edeaf94365d26fdff96a5a3606997183f99. Previous 29 tests were recorded in Phase 7; not rerun in this phase. No full supported-engine build, SQL or real provider verification. PostgreSQL execution remains unresolved. No actual credential, data, configuration or transport changed.

## UI / manual / release
No user-facing changes or filenames introduced in the application. Existing UI and manual unchanged. All production gates remain disabled; release NO-GO.
