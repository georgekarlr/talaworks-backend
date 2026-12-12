# D3 writer-fence boundary and verification continuation

## Goals and decisions
Preserve the existing manual final-product CI policy, all disabled activation gates, independent authority requirement, and current UI. Harden the existing quiescence verifier; do not implement a synthetic production attestation issuer or introduce a competing database fence. No new tables, credentials, provider calls, live routes or migration.

## Specific cause and solution / before and after
Previously, the authority and actor verification callbacks could ignore cancellation, leaving an awaited verification pending until they returned. The authority-specific five-second signal started only after the first actor check. Failed checks were not terminal to the verifier instance. Now snapshot the target before the first await, bound the entire check (initial actor verification, independent authority response and final actor verification) by the earlier of target expiry and five seconds, race injected promises against cancellation, and permanently reject subsequent checks after an in-flight failure. Retain existing five-check allowance, signature and exact payload validation, target/fence identity binding and verified actor/session. This prevents a late response from becoming a positive verification; it does not forcibly stop arbitrary callback work or prove provider quiescence. The authority remains responsible for honoring cancellation and durable writer exclusion. No automatic retry, new grant, or deletion authority.

## Architecture and existing database fence
```mermaid
flowchart LR
 A[Single / multipart writer] --> B[Durable signed dispatch spend]
 B --> C[Provider write may still be in flight]
 D[Owner recovery job] --> E[Existing immutable attempt freeze]
 E -. blocks new dispatch observation publication .-> B
 C --> F[Independent positive drain proof - unresolved]
 E --> F
 G[Physical credential isolation - unresolved] --> F
 F --> H[Independent signed attestation - unresolved]
 H --> I[Deadline-bound verifier]
 I --> J[Separate cleanup runtime]
```
Source inspection confirmed the existing workflow_recovery_freeze_guard_v1 acquires storage_lock_budget_v2 and rejects new records after an immutable recovery job exists. It is attached to single and multipart dispatch and observation tables and the publication table. Recovery scope also acquires the storage budget lock before approving the job. This is an existing database-level admission freeze candidate, not an executed or verified concurrency guarantee. A committed dispatch can still have an outstanding or uncertain provider operation when the job freezes the ledger; the freeze even prevents recording a normal late observation. Therefore the existing freeze, elapsed grace, provider list absence, and positive recovery inspection must not be equated with positively drained writers or no external writer. Do not infer or sign a fence attestation from these facts.

## General and specific implementation sequence for the remaining independent authority
1. Map every writer ingress to the exact canonical physical object identity, binding fingerprint, attempt and immutable operation ID. Include single put and multipart start/part/finish, any direct provider credentials or previously issued upload URLs, alternate worker paths and physical aliases. Reject unprovable alias and out-of-band writer isolation, including BYOS destinations where customers retain independent writer access. Existing unique object identity and signed spends are necessary but insufficient.
2. Review the existing durable database freeze and writer admission ordering in a disposable database. Prove that a committed pre-freeze spend is visible to the authority and post-freeze spends cannot be admitted, across separate database sessions. No second unmetered table or independent lock scheme without accounting/ownership review.
3. Establish a separately authorized durable positive completion/drain protocol for already admitted provider operations. It must distinguish completed operations from uncertain, lost-response, crashed or possibly continuing requests; the normal recovery-frozen observation path cannot simply be reopened. Do not treat an expired lease, worker restart, or list result as positive completion. Define evidence retention, immutable identities and accounting before adding storage or privileges. Hold uncertain attempts.
4. Enforce physical writer credential isolation and establish a trustworthy inventory of previously issued provider capabilities. Deploy an independently owned signing service only after admission, drain and credential proofs are established. Its durable fence cannot expire while provider cleanup is possible; no automatic unlock on timeout. Bind its response to the existing exact target, actor, session, challenge, fence ID and validity bounds. The verifier is not an issuer. No production key is created here.
5. Verify races, late and uncertain writes, aliases, expired/replayed/wrong-target attestations, unauthorized writer credentials, unavailable authority and restart in isolated environments before reviewing cleanup activation. Keep all workflow flags disabled until explicit coordinated review.

## Verification record
- Actual isolated Node 22.16.0 tests: 17/17 quiescence verifier and 8/8 backend recovery parser passed. Six new tests cover authority ignoring abort, initial/final actor checks ignoring cancellation, terminal invalid proof, changed fence and target expiry bounding stalled work. The verifier and test Git blob hashes match the locally tested copies.
- Existing frontend isolated parser and selection tests rerun: 15/15. Combined 40/40 targeted tests, zero failures/skips. These are not full repository tests, database integration, provider verification or browser tests. Local Node is below backend declared minimum 22.18.0.
- GitHub DNS resolution still unavailable locally; no Bun or PostgreSQL executable. Backend package-lock.json exists and existing Backend CI and Workers compatibility review workflows are manual-only; retain that intentional policy. Previous reconciliation commits had no recorded push/pull-request run. Do not add push-triggered CI or dispatch deployment workflows. The connector does not expose a manual workflow dispatch action.
- Frontend package.json declares bun@1.4.4; bun.lock, bun.lockb and package-lock.json were not found at the review branch root. Establish and review an actual generated frontend lockfile with declared Bun version and registry access; do not invent one. Then use frozen dependency installation and run the configured lint/build/test in the isolated environment. For backend, select the review branch in the existing manual Backend CI and Workers compatibility review workflows, using the existing locked dependency installation and loopback-only test policy. Collect actual results before claiming completion. Do not upload production credentials.
- Full route inventory, zero-transport fixtures, historical SQL candidate execution, concurrency, browser integration and independent authority implementation remain outstanding.

## Release disposition
Stage 8 remains partial. No provider activity, migrations, deployment, merge or activation. No frontend behavior change; manual unchanged. Independent fencing authority remains a release blocker, not implemented by this verifier hardening.
