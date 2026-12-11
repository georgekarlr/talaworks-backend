# 13D10E — private canonical operation bindings

2026-12-10. Predecessor 6ae08818af1faa24b092ecef2e1018d7edc73833. Existing production Supabase database. Migration acknowledged successful, no post-migration verification.

## Goals, decisions and before/after

Before: disabled guard/hook and canonical live-session validator installed, no operation bindings. After: five private operation helpers, transfer-owner-only column permissions and scoped RLS, exact non-mutating canonical helper grants and machine guard calls. No public RPCs, external machine execution, hook registration, machine subjects, legacy mutation grants, provider/credential changes, cleanup owner grants or storage gates. Existing UI, filename privacy, manual and API-only Worker unchanged.

## Logic

Adapt 13D7O to actual 13D10D live-session boundary and catalog signatures. Reuse actor() for live ordinary account/session, require active canonical principal, reject registered machine subjects. Machine authentication and exact original claim comparison precede binding; manifest verifies destination ID/mode/fingerprint/runtime eligibility; rejects null record-only selector. Set all three JWT GUCs consistently because actual auth.jwt() prefers singular. Future enclosing wrappers must preserve original authenticated claims and restore singular, plural, sub, manifest and saved machine GUCs on success; failures roll back subtransaction. No operation wrapper installed; do not apply old 13D7P/Q or 13D9J unchanged. Existing machine guard remains hard-denied.

Exact column reads on six relations: principal restricted to bound subject, reservation reads to destination manifest, output drafts through manifest-scoped reservations, gate singleton, registry purpose/subject/enabled. Reservation helpers match exact submission/draft/object/attempt/destination. Lifecycle preflight VOLATILE for live guard context manipulation. No raw managed Auth reads/policy change, table-level grant or domain mutation permission. Cleanup access explicitly deferred. These scoped reads are not full domain authorization; future wrappers must apply all canonical predicates. No provider dispatch permission.

Atomic install guards pin inactive state, dependency ownership, exact role memberships, function ACLs and absence of broad owner table access. Temporary installer SET and schema CREATE revoked before commit; original creator memberships restored. First submission rejected for PL/pgSQL record/catalog alias collision; second corrected submission accepted. No separate post-install verification or application-function calls.

## Architecture

```mermaid
flowchart TD
 M[Disabled machine guard] --> B[Private operation binding owner]
 B --> A[Canonical live actor and session]
 B --> D[Exact destination manifest]
 D --> R[Manifest-scoped reservation reads]
 A --> P[Active canonical principal]
 R --> O[Future canonical operation RPCs]
 O -. not installed .-> W[Worker storage runtime]
```

## Cause and solution

Historical draft assumes managed Auth table grants/policies unavailable to production installer. Reuse canonical actor boundary, narrowly scoped owner reads, preserve legacy JWT context precedence, withhold external and cleanup access.

## Implementation sequence

1. Install five private helpers and narrow transfer-owner permissions (this increment).
2. Reconcile required operation RPC inventory, actual D2 signatures/ACLs, canonical adapter guards and all JWT restoration paths. Retain required reservation/read/domain operations and canonical v2 mutation paths; do not install obsolete public mutation RPCs just to revoke them. Destructive cleanup denied.
3. Prepare and install reconciled canonical v2 migration; actual Auth hook/account provisioning and session visibility, backup/restore, credential retirement, durable admission, destination budgets remain unresolved. Activate issuance only after operation/runtime boundary enforceable.
4. Register production services, update manual only if workflow changes, finished-product testing and fixes at requested checkpoint.

Migration: `talaworks_13d10e_private_operation_bindings`. Exact accepted SQL: [sql/hosted-machine-operation-bindings-13d10e.sql](sql/hosted-machine-operation-bindings-13d10e.sql). No Google Drive, CI, builds, tests, post-migration verification, deployment or new infrastructure. Candidate operations remain disabled; no claim of operational issuance, complete permissions or readiness.
