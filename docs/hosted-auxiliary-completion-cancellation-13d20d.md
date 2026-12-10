# 13D20D — auxiliary completion accounting and unclaimed cancellation

## Goal and decisions
Preserve real user sessions, RLS, shared PostgreSQL and one organization logical quota. No provider billing/usage/plan checks, isolated database, backup or CI. No deletion of uploaded files or activation without positive evidence.

## Before / after
Before: only canonical attempt/dispatch rows drew down attempt reserves; all applicant cancellation was blocked by the old cleanup feature gate. After: exact post-claim transfer evidence, committed attachment rows, output generation/commit metadata and unpublished attempt recovery-job growth draw down their own completion hold. The retained-charge trigger now evaluates canonical ledger existence with database-owner visibility, including object ID, rather than relying on a restricted writer's row visibility. Existing domain authorization is unchanged.

Applicant removal becomes cancellation-only for a never-claimed reservation. The existing authorized function locks organization/group/draft/reservation, checks current revision, and denies if any canonical/legacy transfer, multipart session or committed evidence exists for that scope/object. Release only its unused logical file allocation; no provider call, no content deletion, no release of an attempted file. Existing status and page projections advertise cancellation per exact reservation. Staff unclaimed cancellation also checks historical claims. The unregistered user serving candidate permits the existing applicant cancel route. Old cleanup request initiation is intentionally denied; stored, unknown or attempted files require the future separately authorized recovery/removal mechanism. No activation, no new RPC grants, no provider credentials.

## Architecture and logic
```mermaid
flowchart LR
 U[Authenticated user] --> R[Existing scoped reservation command]
 R --> C{No recorded claim?}
 C -->|Yes| L[Cancel unused file allocation]
 C -->|No| H[Retain charge / future verified recovery]
 A[Exact attempt evidence rows] --> M[Transactional organization meter]
 M --> Q[Consume attempt completion reserve]
```

## UI
Adapt current attachment panel; existing Cancel reservation action and confirmation, existing neutral attachment labels. Page/status contracts unchanged; canRemove is true only for an unused reservation. Actual stored-file removal remains unavailable. No new filename or layout. Manual must describe cancellation-only behavior when integrated runtime is deployed.

## Remaining work
1. Apply this migration and commit candidate route and documentation.
2. Complete exact publication auxiliary submission/draft revision and audit accounting, bounded critical permission/retention growth, paid-term admission and hard-limit interlock. Reserve estimates are untested; hard enforcement stays off.
3. Implement provider-specific positive evidence recovery and authorized version deletion, with durable one-use cleanup intent and independently established quiescence. Never infer absence or retry an uncertain delete. No old machine credentials or cleanup enablement.
4. Connect real B2 and eligible merchant configuration, checkout transport, payment lifecycle and production deployment; test finished product. No CI, builds, tests, postchecks or provider usage/billing checks.

This phase does not make stored-file deletion operational and does not complete hard quota enforcement. Existing source candidate is not registered; no user-facing change deployed by this phase.
