# D3 Phase 45A — operational custody policy and evidence register

## Verified baseline
Phase 44B 18fc5ccd1b5af32f0c524e20d95afee1f95eae55; CI run 49464999241 passed 588/588 tests in both supported Node matrices and all six PostgreSQL persistence rehearsals. Authentic stale custody prefixes and stale restored databases were rejected under a separately retained latest head.

## Goals and decisions
Define the minimum operational controls and accountable role categories before proposing any actual service configuration. Keep the policy module pure, composable and inactive. No real signer, endpoint, credential, infrastructure deployment, database change or permission grant. An evidence reference is not proof of a control. This phase deliberately has no accepted or release-ready state.

## Specific cause / before and after
Earlier tests prove bounded synthetic reference verification but do not establish operational independence. An unsigned checklist or a self-asserted verified flag could incorrectly turn a test pass into a release decision. Use a fixed versioned requirement catalog, exact input shapes, distinct evidence references, explicit missing/synthetic/external-claimed classifications, deterministic report digest and unconditional NO-GO. External claims must be independently reviewed; the module does not establish their provenance.

## Operational responsibility and minimum evidence
The role labels below are responsibilities, not assigned people or proof of independence. Before any external configuration, the project owner must designate accountable operators and establish separate administration and least privilege.

| Control | Accountable role | Minimum evidence for future independent review |
|---|---|---|
| Administrative separation | Security governance | Responsibility assignment, distinct administrative domains and tested denial of cross-domain writes |
| Key custody | Key management | Key inventory and attested custody, distinct keys, access audit, approved rotation and revocation exercise |
| Latest-head custody | Recovery custodian | Independently protected authenticated monotonic reference, simultaneous rollback and loss tests |
| Authenticated transport | Platform security | Peer authentication, scoped authorization, network isolation and negative access tests |
| Trusted time | Platform security | Trusted clock provenance, bounded skew, unavailable/invalid clock denial |
| Evidence durability | Backup operator | Retention policy, complete evidence inventory, integrity and independent backup verification |
| Restore rehearsal | Recovery operator | Isolated restore report including current, stale, tampered and incomplete evidence |
| Incident/revocation | Incident response | Freeze and containment procedure, revocation drill, escalation, reviewed re-pinning |
| Provider completeness | Publication operator | Authoritative provider reconciliation, complete inventory and handling of unresolved outcomes |
| Release review | Release governance | Independent approval records for exact scope and policy version, documented blockers and decision |

## General and specific logic
Validate policy identity, stream and bounded register. Reject unknown or duplicate controls, reused reference digests, unknown classifications, malformed digests and extra fields. Produce ordered immutable control results. Missing records remain missing; synthetic evidence remains synthetic-only; external claims remain external-review-required. Every control stays unaccepted. A deterministic report digest binds the policy, stream and evidence classifications. It is not signed and must not be treated as a permission or approval.

## Architecture
```mermaid
flowchart LR
 P[Fixed versioned requirements] --> V[Strict evidence register review]
 E[Submitted reference digests and provenance claims] --> V
 V --> R[Immutable ordered blocker report]
 R --> G[Future independent human and evidence review]
 R --> N[NO-GO; execution disabled]
```

## Implementation steps
1. Define ten minimum controls and accountable role categories, fixed policy version and domain-specific digest.
2. Validate exact stream-scoped evidence register and reject unknown or duplicate claims.
3. Derive immutable ordered blocker report with deterministic digest and counts. Never interpret claims as verified controls or enable execution.
4. Test empty, synthetic-complete, external-claimed-complete, mixed, invalid and self-approval cases.
5. Run isolated branch CI, retaining all existing persistence suites.

## Operational recovery policy
If trusted latest head, authenticated clock, complete evidence, required keys, or independent review is unavailable: hold publication, dispatch and retry. Preserve evidence and unresolved outcomes; do not infer rejection or success from absence. Escalate to the designated incident and recovery operators. A restore review remains historical reference-only; any re-pinning, key rotation or release requires separate authorized procedures, independent evidence and explicit approval. No real incident process is executed in this phase.

## UI and manual
Reuse existing composable architecture and UI design. No routes, visible filenames, user-facing behavior or manual change.

## Limits and next
No real operators, independent storage, key management service, time source, authenticated transport, provider completeness evidence or approval is established. Evidence digests are references, not verification. A policy report is neither authenticated nor rollback-resistant. Phase 45B should define the independent evidence-review and recovery acceptance boundary, not automatically activate D3. Release remains NO-GO.
