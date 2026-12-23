# D3 independent terminal collector — trust review and provider proof blocker

## Goals and decisions
Prepare the private completion evidence review for independent collector key rotation, retirement and revocation. Do not manufacture a positive provider-terminal evidence source, signer, authority or deployment. The current B2 operations and application-owned observations are insufficient to prove all in-flight and previously authorized writes have drained. Keep all 11 workflow capability definitions off, the evidence and dedicated reserve schemas closed, existing quota balances untouched and the application interface/manual unchanged.

## Specific cause / before and after
Before: the private evidence review and replay planner accepted one pinned collector ID/public key. Rotation would prevent verifying mixed stored history and new receipts, and the contract had no way to reject a revoked key against a currently expected trust revision. After: require a bounded registry scoped to the exact organization, destination, binding mode and fingerprint, with the independently expected revision. The registry supports distinct pinned Ed25519 public keys (up to 16), canonical DER and unique collector IDs/key bytes within the snapshot. It defines half-open issuance validity windows. Active unexpired keys may be used for new proposed receipts recorded within their window. Retired and expired keys can authenticate stored history and exact stored replay only; they cannot introduce a new row, even with a backdated signed recording time. A revoked key invalidates receipt review including stored history/replay; preserve held state, do not overwrite history, release capacity or silently omit those rows. Existing receipt payload, signature domain, immutable row shape, exact scope, operation identity, coverage, chronology and accounting remain unchanged. The former single-pin argument is rejected; both existing fixture suites are migrated.

## General and specific logic
- The trusted configuration input has requiredRevision and registry, with the latter's exact revision, organizationId, destinationId, bindingMode, bindingFingerprint and keys. Each key has collectorId, publicKeyDer, notBefore, notAfter and state. Treat collectorId as the immutable key identity for v1 receipts; future rotation uses a new ID and new key. Use bounded exact keys, valid epoch values, reject sparse/malformed/duplicate entries, compare registry revision to independently supplied required revision and validate exact binding. A retired key's issuance window must already have ended. No default key, secret, provider credential or key generation in source.
- Review verifies signed receipt against the selected pinned key and issuance window, without trusting unsigned metadata or making an authority assertion. The review returns trustRevision and eligibleForNewReceipt per verified receipt; these are private review metadata, not new persisted columns. The existing ingestion planner permits historical receipts only as already-stored rows or exact replay, rejects historical new rows, and rechecks new candidates against the combined receipt set before returning. Revoked or unknown keys fail the whole plan. A valid replacement signed by a different collector for the same operation is still a conflict, not an update. All results remain non-authorizing with physicalDrain/externalWriters unverified.
- The configured registry and required revision are trusted inputs, not facts established by this pure module. Duplicate key bytes are rejected within a snapshot only; preventing relabel/reuse across revisions requires a durable immutable key history and independently authenticated monotonic revision source. A stale registry paired with a stale expected revision is not detected by this contract alone. No actual registry service, collector key custody, live revocation, signature issuer, role grant, transaction, storage write or proof of independence exists. The future transaction must read current trusted revision, preserve revoked key history, reverify before commit, and fail closed on a change, missing trust or compromise.
- No new UI or frontend logic, original filename, user-facing capability or manual change.

## Provider-specific ingress and proof source review (source only)
Reviewed the B2 single transfer runtime, multipart runtime, shared B2 stores, canonical older storage attempt boundary, outer workflow storage route, ordinary user storage outbound policy, destination manifest, recovery inspection and positive removal adapter on the candidate branch.

| Canonical operation | B2 mutation | Relevant capability/read path | Remaining proof gap |
|---|---|---|---|
| Single put | b2_upload_file | b2_authorize_account and b2_get_upload_url, then exact response/readback | An admitted request or reusable upload authorization may remain unresolved; a version/readback does not exclude later writes |
| Multipart start | b2_start_large_file | account authorization, exact object and unfinished/version checks | A started upload is not a physical writer fence |
| Multipart part (2,3) | b2_upload_part | b2_get_upload_part_url and exact part checks | A matching part does not prove previously authorized or outstanding writes are excluded |
| Multipart finish (4) | b2_finish_large_file | exact part manifest, file info/readback | Finished file evidence concerns the identified generation; it does not prove absence of all other writes |
| Older ordinary transfer surface | canonical-provider-attempt.ts and user-storage-outbound-policy.ts | similar B2 write/capability endpoints | Shared physical namespace/credential alias exclusion must be established across runtimes, not assumed from distinct logical IDs |

Both D3 compositions obtain a committed signed spend before forwarding one mutation in their request-owned lane. They restrict outbound actions, exact body/target and redirects, close local lane on exit and ordinarily record observation after successful adapter return. These are source-level controls, not proof that a timed-out request ended remotely. The recovery freeze stops new ledger admissions and ordinary observations/publication, but cannot attest the fate of already forwarded requests. Single and multipart upload capability issuance currently occurs within the request's provider lane; the reviewed code does not establish a durable independent inventory of every issued capability and its terminal exclusion. Inspection is read-only and exact target checks remain useful for recovery; do not reinterpret listing, part info, successful readback or no matching object as a signed terminal drain receipt. The removal adapter still requires independent quiescence checks before and around provider mutation.

Official Backblaze Native API references reviewed on 2026-12-12:
- https://www.backblaze.com/apidocs/b2-get-upload-url
- https://www.backblaze.com/apidocs/b2-get-upload-part-url
- https://www.backblaze.com/apidocs/b2-finish-large-file
- https://www.backblaze.com/docs/cloud-storage-file-versions
- https://www.backblaze.com/docs/cloud-storage-application-key-capabilities

The upload URL and token pairs are documented as valid for up to 24 hours (or until the endpoint rejects an upload). This is not the shorter local request deadline or recovery grace. File versions and multipart finish reconciliation provide object-specific observations. The reviewed API descriptions do not supply the required universal per-admission terminal-drain and external-writer-exclusion attestation. Do not assert a provider-side guarantee, or assume key deletion or token expiry resolves an already in-flight request. Account/bucket/prefix fingerprints alone are not proof of exclusive physical access. BYOS with uncontrolled independent writer access remains ineligible for positive exclusion. No provider requests or credential access were performed.

## Architecture
```mermaid
flowchart LR
 A[Canonical admitted writes] --> B[Independent terminal proof source - unresolved]
 B -. future trusted receipt .-> C[Scoped collector key registry]
 C --> D[Exact signed receipt verification]
 D --> E[Replay / conflict planner]
 E --> Q[Proposed capacity review only]
 E -. blocked persistence .-> H[Closed evidence table]
 X[Previously issued capabilities and external writer exclusion - unresolved] -. required .-> F[Independent fencing authority]
 B -. required .-> F
```

## Required continuation
1. Resolve the provider proof blocker before developing a production signer. Establish a separately administered egress/admission and durable completion/capability journal, with authoritative physical scope mapping and actual provider terminal semantics. Inventory single and multipart capability issuance and mutation, all alternative provider paths, retries, previously issued authorization and external writers. Obtain documented provider guarantees or independently verified architecture evidence that every admitted operation can be positively resolved and that no additional writer can act. If a request is uncertain or a destination is uncontrolled, hold it; do not synthesize completion from ordinary responses, lease expiration, local promises, listing or grace periods.
2. Specify immutable independently administered key history: scoped monotonic registry revisions, current revision authentication, per-key immutable identity/DER, no relabeling of retired/revoked keys, separation from writer/cleanup/fence signing keys, bounded retention/rotation and compromise review. Define historical-key retention and safe behavior when the bounded registry fills. Do not prune history to pass verification; hold when complete trusted history cannot be supplied. Verify current trust and admission scope in a reviewed atomic transaction; no unsigned caller-controlled trust or fallback.
3. Establish actual disposable PostgreSQL and supported-runtime checkout verification. Measure canonical row bytes and supporting evidence retention, review dedicated allocation and settlement and test serializable behavior under the existing lock order. Evidence and hold schemas remain CHECK(false). Only a future independent verified ingestion design may propose a guarded change after explicit review; no such change here.
4. Test end-to-end races (late provider requests, unknown commit, concurrent admission/freeze, rotation or revocation during ingestion, stale registry, conflicting evidence and external writers), and then evaluate independent fencing authority. Full frontend build and backend manual CI remain required. Do not activate on source tests alone.

## Actual verification
Executed 35/35 isolated backend tests with Node 22.16.0 using type stripping: 11 new collector policy and rotation cases, 12 migrated signed receipt verification cases, and 12 migrated ingestion/quote/reserve composition cases. All passed with zero failures or skips. All six local runtime module hashes (including scope, inventory and unchanged reserve review) and three test hashes were checked against committed review-branch blobs. Test keys are ephemeral and test-only. No full typecheck, supported-runtime full repository tests, PostgreSQL execution, provider integration, real registry or collector service verification. Local checkout remains blocked by GitHub DNS resolution, and PostgreSQL/Bun unavailable. No frontend tests rerun in this turn.

## Release disposition
Stage 8 remains partial. Key lifecycle verification and provider ingress review are implemented, but independent terminal evidence collection, durable registry trust, actual atomic ingestion, physical writer exclusion and fencing authority remain release blockers. No migration, provider action, production credentials, allocation, deployment, merge, activation or user manual change.
