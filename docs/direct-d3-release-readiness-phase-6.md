# D3 release readiness — phase 6: closure and writer coverage evidence contracts

## Goals and decisions
Continue from 9559d9a6a6c94e3269640cedf54aa3c1d4eb4c93. Define deterministic, review-only evidence reference contracts. Do not create an issuer, trust a digest as proof, write application state, invoke a provider, add a credential, or enable any gate. Because the actual evidence source and independent trust chain are unresolved, this is structural validation, not authentication or operational evidence verification. The phase 3 and 5 database rehearsals remain separate and unexecuted.

## Specific cause and before / after
Phase 2 accepted syntactically valid evidence digests as references, intentionally without underlying evidence validation. Phase 4 bound journal identity and Phase 5 prepared transactions. The new pure module recomputes closure references from exact typed records and checks the whole closing journal against those records before reviewing exclusive-coverage references. Missing, extra, duplicate, mismatched, stale, or short-lived references are denied. Upload-token issuance is distinguished from the upload itself; the existing B2 upload authorization paths are reusable credentials, not proof of no later write. Bucket/prefix-scoped tokens can reach more than one object; the authority must establish namespace-wide coverage, including historical issued tokens, not merely an object's journal.

| Concern | Before | After (review only) |
|---|---|---|
| Closure | Opaque evidence digest | Exact identity/operation/role/class and admission/dispatch/closure sequence, recomputed reference |
| Never dispatched | Generic closure reference | Admission revocation and dispatch exclusion references |
| Dispatched writer | Generic closure reference | Positive provider outcome and in-flight drainage references |
| Upload token | Same generic closure shape | Token inventory, unusability and descendant drainage references in addition |
| Coverage | Generic reference | Twelve minimum domains, exact reviewed journal/fence/job/operator session and validity window |
| Decision | Model state | Explicit references-consistent-only status, not a permission |

## Architecture
```mermaid
flowchart LR
 J[Complete closing journal] --> R[Exact closure reference reconciliation]
 C[Independent closure records: future] --> R
 T[Token inventory, unusability, descendant drainage: future] --> R
 R --> V[Coverage reference review]
 D[Independent coverage records: future] --> V
 V --> S[Structural consistency only]
 S -. independent provenance and operational proof still required .-> A[Future authority]
```

## General and specific logic
- Every admitted writer must have one matching close record. Replay existing model and transaction head; require closing state, D3 workflow identity, no outstanding operations, exact closure count, no duplicates, identity digest from the empty canonical journal head, role/class/request/admit/dispatch/closure sequence matching the replay, and exact recomputed digest matching the journal closure event. A concluded synthetic writer is not proof that its provider work actually finished.
- Never-dispatched references require both durable admission revocation and exclusion of possible dispatch, not an expired approval or a missing log. Dispatched/uncertain writers require provider outcome and in-flight drainage. A token issue additionally requires exact inventory of issued/reachable tokens, evidence tokens are unusable and descendant work is drained. Token expiry alone, a listing absence, timeout, local counter or process death never supplies those records. Real provider semantics, reusable account/upload/part credentials and all operations potentially reachable from them need separately reviewed evidence. The future durable token journal must account for tokens whose issuance outcome is unknown, restrict credential custody and track descendant calls across objects; do not store raw token secrets in these references.
- Twelve minimum coverage domains: D2 applicant, D2 output, D3 workflow, maintenance, older runtimes, historical in-flight operations, provider credentials, upload-token namespace, external writers, provider background activity, physical aliases, durable fence. Each requires an independently established record, including explicit non-applicability evidence where appropriate. A hash or fixed list alone is not inventory completeness. Bind the coverage reference to exact identity, journal head, fence/job/actor/session, inventory digest and coverage window. Thirty-second reference freshness is a provisional review policy consistent with the existing attestation verifier's short validity; it does not make an expiring lease a durable fence. Use an independently trusted clock in future authority. No automatic confirmation, dispatch or release.
- The pure function deliberately returns only references-consistent-only, a coverage reference digest and the reviewed head. It does not authenticate a reference issuer, establish evidence content, enumerate actual provider tokens, decide external writer exclusion or sign a proof. Equal-looking or fabricated digests may pass this structural layer; callers must never treat it as a trust boundary. BYOS remains blocked unless exclusive custody and external writer exclusion can actually be demonstrated. Existing pure model and Phase 4 append planner still permit syntactic references by design and are not operational.
- Future transaction must load complete authenticated immutable records in the locked canonical scope, independently revalidate source provenance, content digest, evidence kind and exact scope/operation/token relationship, authoritative timestamps, job/operator session and deployment inventory; then confirm a durable fence only if real coverage and drainage are established. No service or SQL change in this phase. Do not add a signer until this trust boundary is real.

## Step-by-step next implementation
1. Audit every D2/D3/maintenance/provider-token issuance path against the twelve coverage domains and map actual provider side effects and credential reach. Inventory old deployments, direct writers and provider background operations.
2. Prepare a closed shared writer admission interface and adapter inventory. No direct provider call from unreviewed code; no live mounting or credential changes. Account for reusable token issuance before any effect can leave. Evidence contracts must remain disconnected until authority and provenance exist.
3. Obtain the isolated supported environment, run phase 3 and 5 PostgreSQL rehearsals, and validate actual canonical registry, quota accounting, journal locking and evidence persistence. Design authenticated record retrieval and token lineage/namespace journal with durable recovery from unknown outcomes. Never drop unresolved history.
4. Independently verify provider drainage/exclusivity, including BYOS or decline attestation. Review actual issuer architecture only after evidence trust and all mutation paths are established. No production activation until all prerequisites pass.

## Executed verification
Eight new synthetic evidence tests and fifteen existing model/transaction tests ran together using local Node 22.16.0: 23 passed, 0 failed. Source/test Git blobs checked against local copies: 1d1b85fcd3ba3135442628a0e989a21eab85273d and 81d3fdb898f48d79e8c705f1900752b2c02457c9. Dependencies previously verified by blob hash: model d02a4ad4f9369361e851bbfc508cbb274b4dce60, transaction 2ab902b4d3973b261e77d2f486a55545f76b990c, BYOS binding 07354bd69d84e7fb53bf50f65bd36d3483579a47, manifest 6082d72d8ef766094a0539271c1953b0a8e895eb. No full project typecheck/build, supported-engine run, SQL test or external verification; PostgreSQL binaries unavailable. Synthetic references only. No provider request, deployment, production database access or live mutation.

## UI / manual / release
Existing design and manual unchanged: no new user-facing behavior or filenames. All production capability gates remain disabled. Release NO-GO.
