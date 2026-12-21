# Inactive operation bindings — 13D7O

2026-12-09. **REVIEW DRAFT / UNEXECUTED.** Prior 13D7N 8413148fe0f5f84c1edaa45d23d5c1706045146a is a hook review draft, not installed. Preserve Free-tier production target, development-first and deferred CI/manual testing. No new subscription or environment.

## Goals and decisions / before and after

Before: five shared binding helpers embedded in disposable transfer/output/lifecycle fixture files; dedicated inactive foundation, guard and hook drafts. After: [inactive operation bindings draft](sql/hosted-machine-operation-bindings-draft.sql) stages these five exact helper definitions separately with source-derived transfer owner privileges and bounded catalog assertions. No public RPC, canonical function replacement, storage mutation EXECUTE grant, Auth hook invocation grant, caller role membership or registry entry. Multipart ledger privileges and all operation wrappers intentionally deferred. Preserve existing ordinary authentication and legacy SQL login guards. No UI or filename privacy changes.

## Specific logic

- bind_manifest(jsonb,boolean): exact keys, one to 32 unique destination UUIDs, supported binding modes, matching 64-character fingerprint and canonical physical binding. Transaction-local destination context reset first; active mode checks existing runtime gates and configured destinations. Record-only mode intentionally skips active gates, not physical identity checks. Only fixed operation wrappers may select this mode.
- bind_actor(uuid,uuid): excludes machine subjects; checks active canonical principal, confirmed active non-anonymous account, associated live session, binds transaction-local request claims and validates canonical actor. No proof of possession of the user token by this helper alone; future trusted Worker must independently authenticate original user and bind that exact subject/session. Not a public or machine-callable impersonation interface.
- require_reservation and require_output_reservation: check exact applicant submission/reservation/object/destination or staff draft/attempt/output reservation/object/destination, with unreleased output requirement, against bound manifest.
- lifecycle_preflight(uuid[]): rechecks original machine claims from the private transaction-local context, exact unique destination set and file lifecycle/base gates. Future canonical adapter and wrappers must establish/restore this context after verifying original machine identity; no canonical replacement or grant to its owner in this phase.

Four helpers are invoker functions; lifecycle preflight is definer, all empty search paths and dedicated transfer owner. Eight read policies and 35 explicitly named read columns from exact fixture matrix; no multipart ledger read yet. Cleanup owner receives no new direct data privileges and only the private machine_ok guard grant; transfer owner receives that guard and raw claims guard for lifecycle. Three exact canonical binding dependencies granted to transfer owner (actor, physical binding match, runtime destination configured); full transitive behavior not established. No storage operation grant. Existing Auth RLS policies are not replaced. Read policies allow named columns across rows; narrower policies and hosted compatibility require review.

## Architecture

```mermaid
flowchart TD
 W[Future trusted Worker: verified user and machine] -.-> G[Original machine guard]
 G -.-> B[Private actor and manifest binders]
 B --> R[Applicant or staff scope checks]
 B --> L[Lifecycle preflight]
 R -. later operation wrappers .-> C[Existing canonical domain]
 L -. later reviewed adapter .-> C
 X[Cleanup owner] --> Q[Cleanup machine guard only]
```

## Specific cause and solution / sequence

Shared helpers mutate transaction-local claims and runtime configuration; caller control or stale context could undermine canonical authorization. Keep helper execution owner-only, authenticate the original machine first in each future fixed wrapper, restore original claims/sub/manifest/machine context on success and establish exception rollback behavior before acceptance. Never expose arbitrary actor binding or trust supplied machine claims. Inert registry and unconfigured issuer continue to deny machine authorization.

1. Privately review earlier preflight, exact target/exposure, installed foundation/guard/hook fingerprints and ACL baselines, recovery and provenance. No hosted install authorized.
2. Review explicit owner attributes, installer authority, existing identity policies, defaults and canonical direct/transitive dependency semantics. Draft includes unconditional review interlock and final ROLLBACK; no migration. Do not remove interlock to execute.
3. Prepare later approved migration with pinned prerequisites, exact grants and post-state assertions; bounded direct data matrix rejects unexpected table, column, sequence, ownership and applicable policy privileges for the two operation owners within selected namespaces. This is not full cluster privilege or semantic proof; existing PUBLIC policies or inherited rights may cause refusal. Do not weaken assertions simply to pass.
4. For rollback, privately capture exact grant deltas and function/ACL/policy state, remove only the five new signatures with RESTRICT and eight added policies after verifying no later dependencies or activation, revoke only newly introduced privileges. Preserve shared prior guard/hook permissions, ordinary identities, registry/evidence and canonical state. No executable rollback supplied. No data recovery guarantee.
5. Next stage operation RPC families separately, including multipart scope, exact owner split, fixed wrappers, no caller grants until review; compare four canonical adapters against actual prior definitions. No live storage until independent witness, all-path fencing/cessation, verified signed issuance, resource and isolated acceptance prerequisites are satisfied.

No tests dispatched or SQL executed. New draft untested; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted. Existing UI/user manual unchanged.
