# D3 Phase 42B — separate disposable witness process

## Verified baseline
Phase 42A commit 427ebd42dceb9c023ec6496a805027113e5bc677, CI run 49387192999: 570/570 tests in each supported Node matrix and six of six PostgreSQL rehearsals passed. Synthetic independent witness signatures and atomic witness digest retention verified.

## Goals and decisions
Separate witness key generation and signature issuance from the publication fixture process. Use a one-shot restricted Node child with bounded stdin/stdout, no private key serialization and an explicit public bundle contract. Keep all runtime execution disabled. No live authority, service credentials, production signer or deployment.

## Cause and before / after
Phase 42A generated both signing contexts in the same process. A distinct key alone does not isolate custody. Phase 42B removes the witness signer import and invocation from the publication CLI. An independent test-only worker generates its ephemeral key, signs the two synthetic expected transitions, emits public attestations and exits. The orchestrator passes the public fixture plan through stdin. The verifier continues using the immutable separately pinned public key and actual database readback.

## Architecture
```mermaid
flowchart LR
 C[Public synthetic plan] --> O[Disposable orchestrator]
 O -->|bounded stdin| W[Restricted one-shot witness child]
 W -->|public bundle only| O
 O --> P[(Independent witness pin DB)]
 R[(Publication readback)] --> V[Existing authenticated review]
 O --> V
 P --> V
 V --> A[Paired CAS with witness digest]
```

## Specific implementation
1. Remove witness signing from publication CLI. Retain only the verification and public-key readback path.
2. Add a test-only launcher with a minimal environment, fixed entrypoint, timeout, bounded input/output, Node permission model, read-only allowlist for source dependencies, no filesystem write or child/worker permission.
3. Worker asserts effective permissions and exercises actual denial of an outside-allowlist file read/write and process spawn. Validate the exact public plan shape, decode bounded ordinary JSON, require the same stream and issuer, and sign only the existing synthetic two-revision plan.
4. Validate the public bundle in the parent; no private key leaves the worker. Integrate before signed stream initialization, verify probe unchanged, retain the existing authenticated review and CAS tests.
5. Add two process regression tests for public-only output, distinct keys, real signature verification and malformed/cross-stream rejection. Run CI for this exact commit.

## UI and manual
No user-facing behavior or new design. Reuse existing composable architecture; no filename display or user-manual change.

## Limits and next
Node permissions restrict ordinary trusted-code filesystem and child-process APIs; they are not an OS sandbox against malicious code. Worker shares host, OS identity, repository code and CI network namespace with publication process; no independent administrative custody or authenticated live transport. Node permission flags here do not enforce network isolation from local sockets; no DB client or credentials are passed. The synthetic plan is supplied by the orchestrator, not independently observed provider events. No trusted live clock, external key store, revocation, rollback resistance or operational authorization. Next: externally retained canonical signed evidence, authenticated historical replay and operational custody design. Release remains NO-GO.
