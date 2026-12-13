# D3 consolidated verification — pass 6

## Goal and decisions
Review operational boundaries, not activate production. Preserve existing six candidate surfaces (attachment, owner, applicant, staff, inspection, cleanup), eleven hard-off capability flags and restricted production forwarding. No new deployment, secret, service binding, provider call or migration.

## Specific cause and correction
The quiescence verifier previously passed a deadline signal into the injected authority but awaited the promise directly. A callback ignoring the signal could outlast the deadline; actor checks also had unbounded waits. Use one deadline for the entire verification (at most five seconds and never beyond target expiry), race injected callbacks against abort, reject late results, pin target before awaiting and check the deadline after final actor verification. No fallback to local counters, elapsed expiry, absence or self-issued proof. A verifier timeout remains an uncertain/held outcome.

## Provider permission boundaries (source inventory)
| Surface | Credential boundary |
|---|---|
| Owner/applicant/staff metadata | Proof signing only; no provider credentials |
| Attachment transfer | Restricted transfer key |
| Inspection | readFiles, listFiles, listBuckets; no write/delete |
| Final cleanup | listFiles, deleteFiles, listBuckets; no write |
| Multipart cleanup | separate key with listFiles, deleteFiles, listBuckets, writeFiles required by existing provider contract; inner lane restricts to exact cancellation, not upload |
The common scoped authorization verifies account, one bucket, exact destination prefix, private bucket and allowed capabilities. Optional listAllBucketNames is allowed in existing code. Actual provider enforcement and credential separation must be verified in a dedicated environment. Do not assume catalog role labels prove real permissions.

## Architecture
```mermaid
flowchart LR
 B[Existing browser / disabled routes] --> G[Reviewed serving surface]
 G --> S[Signed private SQL]
 G --> P[Role-specific provider lane]
 G --> Q[Independent signed fencing authority]
 Q --> V[Bounded signature and session verifier]
 V --> P
 P --> E[Positive evidence]
 E --> S
```

## Operational release prerequisites
1. Obtain complete pinned checkout, full tests, TypeScript build, dependency audit and Worker runtime checks. Existing backend manual CI and compatibility review are not D3 operational tests.
2. Complete disposable SQL prerequisite chain, closed catalog probe and synthetic positive/negative concurrency, isolation and accounting cases.
3. Implement and independently review a durable, exclusive writer-fence authority shared by every writer, across worker instances and restarts. Prove admitted provider writes positively drained (including timeout and multipart ambiguity), exclude all out-of-band writers, verify stable fence IDs and durable scope through expiration. Do not mint attestations from the verifier, local memory or SQL freeze alone. No issuer exists in the reviewed application source.
4. Verify role-specific keys, provider response semantics, private binding authentication and actual Workers compatibility. Never use production keys in fixtures.
5. Review explicit deployment entrypoints, service isolation, rate/deadline budgets, secret redaction, observability and rollback. Current compatibility entry and Node server do not mount D3 candidates. Pages exact forwarding allowlist contains seven legacy paths, no D3. Keep it unchanged until release review. Confirm backend and browser capability advertisement together only after independent authorization and all evidence is recorded.
6. Reconcile the user manual when supported user-facing behavior is actually ready. No layout or user-facing business rule changed here.

## Verification scope
Six offline regression cases cover a valid signed attestation, negative claims, changed fence/replay, abort-ignoring authority, abort-ignoring actor verification, and late result. Synthetic ephemeral Ed25519 fixture keys only. Full integration and real issuer remain pending. No production connection, CI dispatch, database, provider activity, migration, deletion or deployment.

## Actual isolated test results
Copied the verifier, its test and the runtime storage scope dependency from the committed source into a local temporary directory; all three Git blob hashes matched (edf8afa4268ea4c18b422fcb331c6168ac2f0648, ae37793041803534012fe65337c99029ffffc0b6, f74d3c52d1acfd5917686c3ffd479eb97f97497a). Ran `node --experimental-strip-types --test tests/workflow-quiescence-verification.test.ts` on local Node 22.16.0 with no provider, database, service, or production credentials: 6 passed, 0 failed. These tests exercise caller abort and late result rejection, not real cross-worker fencing or actual provider behavior. Local Node is below the backend's supported minimum and this is not a full build or TypeScript typecheck. PostgreSQL and Docker remain unavailable.

## Release decision
NO-GO for activation: isolated tests and source checks are partial evidence only. Independent authority, complete disposable SQL integration and concurrency, full build/runtime tests, actual credential separation and approved forwarding/deployment remain mandatory. Retain all review-only gates and no D3 production mount. The next continuation should prioritize obtaining and validating an isolated test environment and resolving the authority architecture rather than expanding features or marking runtime verification complete.
