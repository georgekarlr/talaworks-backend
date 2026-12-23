# 13D20G — paid data-only admission

## Goals and decisions
Shared PostgreSQL, existing Auth/RLS, 1 decimal GB included in a confirmed standard organization subscription, additional GB USD 1/month. No provider billing/usage/plan checks, backup, isolated database or CI. First enforceable policy restricted to data-only organizations so unfinished provider lifecycle work cannot be stranded. No existing organization automatically enrolled, no new invoice or payment. Current policy is an admission ceiling, not an absolute physical storage cap: bounded essential completion/security records can grow beyond the allowance.

## Before / after and specific logic
Before: blanket CHECK disabled enforcement for every organization. After: private administrative enrollment requires a current matched confirmed paid term, exact allowance, no file destination/history or file-enabled plan, existing case holds and available capacity. Same quota row lock serializes enrollment and each accounting delta. No new public grant. An enrolled organization cannot enter file lifecycle until that policy is extended. Confirmed payment does not silently enroll an organization. Unenrolled organizations remain metered, not enforced; future product activation must explicitly apply enrollment policy to new and existing subscribers.

For enrolled orgs: new rows, positive discretionary growth and reopening intake require a current paid term and sufficient used+reserved capacity. Equal-size/shrinking discretionary edits can remain possible; this is admission/growth control, not a global account freeze. Existing reads unchanged. Decreases and authorized deletes allowed. Case receipt/decision/closure uses existing completion reserves, including submitted-case revision-only updates. Bounded (16 KiB per row) essential case completion and exact permission revocation/pause/audit transitions may exceed quota so expiry or capacity cannot trap cases or prevent revocation. Domain authorization and finite workflow remain authoritative. The per-row bound is an engineering design choice, not a tested aggregate overage bound. New work remains denied if over quota. File mode changes and all metered file lifecycle rows are denied for enrolled orgs; no file-enabled policy claimed. Existing paid settlement remains exact and current-term only.

## Architecture
```mermaid
flowchart LR
 U[Authorized user] --> D[Existing domain writes / RLS]
 D --> M[Organization quota row lock]
 I[Confirmed invoice + checkout + receipt] --> M
 M --> A{Data-only enrollment / admission}
 A -->|Paid term and capacity| W[New work]
 A -->|Bounded essential completion| C[Complete existing case / revoke access]
 A -->|Otherwise| X[Reject new growth]
```

## Implementation steps and UI
1. Install private paid-term predicate, exact critical-operation classification, metering admission and administrative data-only enrollment guard. Do not enroll any organization or alter existing entitlements.
2. Existing owner capacity interface continues reporting enforcement flag and logical bytes. Before live enrollment, clarify in UI/manual that this is new-work admission with essential completion exceptions, not a strict physical cap; surface active paid term and stable errors. No user-facing activation in this migration; guide unchanged.
3. Extend enrollment to file-enabled organizations with provider-publication, cleanup and recovery completion coverage; ensure payment-backed destination allocation and trusted lifecycle execution. Integrate checkout, expiry/renewal/refund policy, actual provider credentials and production entrypoint.
4. Finish product, then test/fix as directed. Runtime SQL behavior, lock contention, reserve sizes, completion exceptions, error mapping and eligibility scope remain untested. No CI, builds, tests, post-migration checks or paid infrastructure changes.
