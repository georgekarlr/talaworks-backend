# D3 release readiness — phase 7: writer adapter inventory and integration boundary

## Goals and decisions
Continue from the verified phase 6 commit fa7e02f580e5ec3af9d811a523bcec81a324d481. Reconcile provider operation families and credential reach before integrating a durable authority. Add an inert composable inventory, not an HTTP allowlist, authority client, signing service, or operational writer admission. Existing provider calls and gates are unchanged. Because actual persistence, evidence provenance and credential exclusivity are unverified, do not wrap or mount live writers yet.

## Specific cause / before and after
Previously the pure journal represented seven writer classes and evidence references. Actual shared B2 access also authorizes accounts on transfer, cleanup, inspection and diagnostic paths. Even a startup check that performs no object mutation can issue a credential with mutation capabilities; rejection or timeout after issuance does not prove that credential never existed. Bucket upload URLs may reach multiple objects; multipart upload URLs bind a provider file/session, and actual writes must bind the canonical object. The object journal alone cannot track these cross-object credentials. The new inventory distinguishes seven logical surfaces and five credential roles, with 15 source-observed B2 operation names. Every classification explicitly returns execution disabled; unknown names or inappropriate combinations return undefined. This is a minimum review inventory, not a complete runtime topology or permission matrix.

| Concern | Before | Phase 7 review contract |
|---|---|---|
| Account authorization | Implicit shared access | Credential namespace issuance review |
| Single upload token | Generic writer class | Namespace reach and descendant tracking obligation |
| Multipart token and part/finish/cancel | Generic writer class | Provider-session identity plus canonical object relationship |
| Single upload/start/delete | Generic writer class | Physical-object dispatch review |
| Legacy maintenance | Separate callers | Ordinary writer obligations for cleanup mutations |
| D3 exact cleanup | Existing signed spend | Separate spend review, not another ordinary permit |
| Read/list/inspection | HTTP lane checks | Explicit read review, not drainage evidence |

## Architecture
```mermaid
flowchart LR
 A[Legacy / canonical / D3 adapters] --> I[Inactive operation inventory]
 I --> N[Credential namespace obligations]
 I --> O[Object / multipart writer obligations]
 I --> C[Exact D3 cleanup spend obligations]
 I --> R[Read-only review]
 N -. future .-> J[Durable credential and writer journals]
 O -. future .-> J
 C -. future .-> S[Existing spend and terminal evidence]
 J -. future .-> V[Independent evidence provenance]
```

## Audited source boundaries at the parent revision
- b2-private-store.ts: createScopedB2Access issues account authorization and lists buckets for all five access roles. Single transfer obtains upload URL and posts bytes; generation reader downloads; removal lists versions/unfinished and deletes exact version. verifyManagedDestination and verifyRemovalDestination authorize credentials even on startup checks. Do not label authorization read-only merely because GET is used.
- b2-multipart-store.ts: start, get part upload URL, upload part, finish, list parts/versions/unfinished, get file info; inspection wrapper reuses read-only functions. b2-multipart-cleanup-store.ts: list versions/unfinished/parts, cancel unfinished or delete finished. Multipart cleanup has writeFiles capability in addition to deleteFiles; actual lane restrictions and credential reach both matter.
- canonical-provider-attempt.ts: canonical D2 single/multipart provider attempt with request-scoped HTTP restrictions. user-storage-transfer-runtime.ts, canonical-multipart-transfer.ts, attachment-runtime.ts and multipart-runtime.ts compose candidate or older paths. Legacy runtime adapters can be constructed with default fetch or injected HTTP, so adding a guard only to D3 serving cannot cover all writes.
- byos-cleanup-worker.ts and multipart-cleanup-runtime.ts: maintenance entrypoints for applicant/output and multipart cleanup. src/ops/multipart-provider-probe.ts: credential authorization diagnostic; also needs credential issuance coverage even without upload. Inventory old deployments and jobs before claiming coverage.
- workflow-attachment-provider-runtime.ts and workflow-attachment-multipart-runtime.ts: exact lane restrictions and shared transfer adapters. workflow-attachment-recovery-inspection.ts uses inspection credentials, lists/readbacks only. workflow-attachment-signed-removal-runtime.ts and workflow-attachment-positive-removal-adapter.ts use separate cleanup catalogs and exact cancel/delete path. Existing worker compositions remain unchanged. D3 final cleanup review uses cleanup role; D3 unfinished cancellation review uses multipart-cleanup role. Legacy multipart cleanup may delete or cancel. These are source distinctions; do not infer actual active roles, provider guarantees or complete deployed inventory.
- All provider endpoint literals in the audited core B2 adapters and canonical/workflow provider, inspection and removal runtime sources are represented by the new inventory. No external provider access, keys or logs were consulted. Source names do not establish actual dispatch coverage; external writers, previous workers, direct credentials and background provider actions remain unverified.

## General and specific implementation sequence
1. Review the exact existing provider paths. Classify account and upload token issuance separately from mutations, with namespace-wide coverage for account/bucket credentials, session-to-object mapping for multipart descendants, and exact physical identity for object writes. A role or endpoint label does not prove authorization. Future runtime must validate actual credentials, exact HTTPS method/host/path/query/body, current actor/session/operation, binding and provider scope using existing restrictions.
2. Prepare the new pure inventory. No raw token, URL, provider coordinate or credential is accepted or returned. No permit, signer, database call, fetch or settlement. Review tests check unknown values, role mismatch, token reach, transfer families, inspection/diagnostics, cleanup differentiation and every recognized combination disabled.
3. Next design the separate namespace credential lineage journal (account authorization, bucket upload token, multipart upload token and derived calls). Pin stable binding and credential identity without storing secrets; reconcile rotation, earlier/unknown issuance, descendants across objects and independently demonstrated unusability/drainage. Define lock order with the existing global budget and object registry to prevent an account or namespace issuance race with object fencing. Do not treat token expiry, an aborted request or a successful single upload as proof.
4. Only after actual PostgreSQL and authenticated evidence record validation, design a shared durable admission boundary for every writer and credential issuance path, including diagnostics, legacy paths and cleanup. Record before provider dispatch; never allow a raw HTTP fallback. Use separately reviewed cleanup spend boundary; no generic writer permit while fenced. Do not mount or activate until all paths are covered and independent operational evidence establishes provider exclusivity.
5. Run supported isolated runtime, full source and database suites, provider contract verification under separate nonproduction approval, then independent issuer review. Keep BYOS denied if external writers cannot be excluded.

## Executed verification
Local Node 22.16.0 (below required 22.18.0), ran all four fencing/adapter suites: 29 passed, 0 failed, including six new adapter tests and 23 prior model/transaction/evidence tests. New module and test blobs 3c98a6912c0236d3e20380ca984bf749eb738cf9 and 7f9d0c1eed70a19bca11c957d44c90bfe38b0168 match tested local sources. Existing six dependency/test blobs match previously verified repository versions. Standalone strict TypeScript no-emit check passed after correcting literal array inference. No full build, supported-engine execution, SQL or real provider test. Existing eleven backend capability flags remain false. No production provider calls, credential changes, grants, migrations, deployment or activation.

## UI / manual / release
Existing interface and user manual unchanged; no new filenames or user-visible functionality. No existing transport modified. Release NO-GO; durable credential lineage and actual trusted evidence and persistence remain unresolved.
