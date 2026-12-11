# 13D8A — private operator and job authorization

2026-12-09. Predecessor 13D7Z 742acace191d6d17c5a92e9e8a4da4dd6f60bfd0. Source-only implementation; no deployment, CI, routine tests, builds or live verification.

## Goals, decisions and before/after

Before: cleanup composition required an abstract job resolver and one-use binding. After: private ES256 assertion verification, durable preapproved job registry and exact cleanup lease/dispatch binding. No public cleanup endpoint or automated deletion. Existing user interface and manual unchanged.

## General and specific logic

- [Job registry](../src/workers/private-cleanup-jobs.ts) validates explicit offline approvals, exact target/destination/fingerprint/manifest, operator principal and session, separate approver identity and expiration. Max 32 retained jobs, no target reuse, no automatic creation, deletion, reset or retry. Bind one active cleanup lease, fence and signed assertion ID once. Retain binding for evidence, including after expiry. Approval genesis is not proof that an approver actually authorized it: trusted offline ceremony and provisioning still required. No runtime approval issuance in this phase.
- [Operator authorization](../src/workers/private-operator-authorization.ts) verifies a private ES256 JWT with pinned public key, issuer, audience, key ID, job/purpose, session, unique assertion ID and at most 300 seconds lifetime. No token logging or persistence. Require live operator session/job authorization check on every resolve and bind, exact active authority observation before binding, lease expiration no later than assertion and approval. No ordinary user token elevation. Actual private signer and authoritative live session check remain unprovisioned; separate issuer must authenticate the real operator.
- Transport-side authorization retrieves the bound job and independently recomputes the cleanup operation HMAC, verifies lease/actor/manifest and job-specific RPC target and destination fingerprint, and requires independent canonical target/credential authorization for every request (including B2 physical generation, Auth and JWKS). No permissive fallback. This callback remains a required port, not an implementation of provider target proof. The existing machine identity, SQL and storage adapter permissions remain authoritative.
- Extend anchored persistence to a fifth operational domain, jobs. Fold execution, dispatch and jobs digests into a new domain-separated witness envelope. Requires fresh reviewed genesis for all domains; no migration of previous witness heads. Separate owner, witness and anchor stores still required. No job writes during provider dispatch. Registry and authorization must be composed using owner-scoped ports; no raw port exposure.
- Conservative single-use jobs, no target reuse and small fixed inventory may limit cleanup progress (including multipart partial progress). A future reviewed lifecycle must support explicit new approved steps without clearing unknown work. No authorization or provider action performed in this increment.

## Architecture

```mermaid
flowchart TD
 A[Private signed operator assertion] --> B[Signature and live authority checks]
 B --> J[Anchored approved job registry]
 J --> L[Active cleanup lease binding]
 L --> E[Cleanup broker and HMAC intent]
 E --> C[Exact job and RPC target authorization]
 C --> V[Mandatory canonical provider target verifier]
 V --> T[Private fenced transport]
 J --> W[Five-domain witness checkpoint]
```

## Cause and solution

An opaque target identifier or asserted operator ID cannot authorize cleanup. Bind a verified short-lived private operator assertion to a preapproved exact job, active lease and persistent one-use record, then check the same binding at dispatch. Do not confuse signature verification with live role authorization or job binding with canonical provider proof.

## Implementation sequence

1. Add durable cleanup approvals and one-time lease binding (this increment).
2. Add private assertion verifier, live authorization boundary and transport-side exact job binding (this increment).
3. Anchor jobs with existing operational domains (this increment).
4. Implement hosted state provisioning/lifecycle, actual private issuer, live operator role source and canonical target evidence. No activation until independent recovery and all other prerequisites are enforceable.
5. Finish existing production-target composition, then perform deferred product testing and bug fixes. Adapt existing UI, keep filenames hidden and update manual only for changed user workflow.

No new infrastructure, secrets, migrations, live provider mutations or feature changes. Source untested and inactive. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
