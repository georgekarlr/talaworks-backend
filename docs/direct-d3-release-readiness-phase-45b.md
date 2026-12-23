# D3 Phase 45B — independent recovery assessment boundary

## Verified baseline
Phase 45A 57dd7955a324ea2c2011e3a545c48dd7cfc370ae; CI 49465244760: 594/594 tests in each supported Node matrix and six of six disposable PostgreSQL persistence rehearsals.

## Goals and decisions
Authenticate separate security and recovery assessment references against independently supplied reviewer pins. Bind both to exact policy report, stream, recovery revision, seal and custody receipt. Re-run full custodied publication archive review, never trust a caller-supplied summary. No actual operational approval state, new route, signer service, secret, infrastructure or deployment.

## Cause / before and after
Phase 45A classified evidence claims without independent review. A generic signature could be replayed on different evidence, or one identity could be used for both reviews. Require two distinct reviewer roles, identities and public keys, distinct from issuer, witness and custodian. Canonical Ed25519 assessment messages bind exact report and recovery scope, explicit decision and short bounded validity. Missing or signed hold assessments remain blockers; malformed, stale, mismatched or forged assessments fail closed. Complete authentic reference coverage still leaves all ten operational controls unaccepted.

## General and specific logic
Validate exact policy register, reviewer pins, supplied time and assessments; compose full custody/archive replay; verify each signature and scope; derive deterministic immutable ordered report and blocker list. The clock is a caller-provided reference, not an authenticated source. Two reviews are reference coverage, not proof of administrative independence or release approval.

## Architecture
```mermaid
flowchart LR
 P[Versioned policy and evidence register] --> V[Independent recovery review]
 R[Full custody and publication evidence] --> V
 K[Separately pinned reviewer keys] --> V
 A[Security and recovery signed assessments] --> V
 V --> B[Immutable scoped report and blockers]
 B --> N[NO-GO / execution disabled]
```

## Implementation steps
1. Add canonical assessment signing message and exact bounded record validation.
2. Validate two independently supplied role pins; reject identity/key reuse across reviewer and custody chain.
3. Compose existing full restore and policy checks, verify exact scoped signed assessments and supplied validity window.
4. Preserve missing and hold decisions, output ordered deterministic report, keep controls unaccepted and execution disabled.
5. Add six Node regression tests for complete reference coverage, hold/missing, separation, signed mismatch, time/signature failure and missing archive. Run exact commit CI.

## UI and manual
Reuse existing composable architecture. No new design, visible filenames, user-facing behavior or manual updates.

## Limits / next decision
Synthetic keys and caller-supplied references do not establish real operator identity, trusted time, independent custody, completeness or release authorization. Reviewer pin and clock remain external trust inputs; signatures do not establish truth of evidence or prevent simultaneous rollback of all trust references. No persistence of assessment reports or actual approval workflow. Additional synthetic approval layers do not establish operational readiness. Next gate is an explicit project-owner decision and actual independently administered operational evidence, or a scoped review/PR of inactive work. Release remains NO-GO.
