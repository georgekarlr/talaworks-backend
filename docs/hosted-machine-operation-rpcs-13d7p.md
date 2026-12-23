# Inactive machine operation RPC families — 13D7P

2026-12-09. **REVIEW DRAFT / NOT EXECUTED.** Prior 13D7O de8a713541d163af5ffd8ffda5f2414a505dac55 remains an inactive bindings draft. Existing Free-tier production target and deferred CI/manual testing retained.

## Goals, decisions, before and after

Before: nine disposable fixture families and exact privilege matrix. After: [inactive operation RPC review draft](sql/hosted-machine-operation-rpcs-draft.sql) assembles 37 private operations (28 transfer, nine cleanup) and 39 public invoker wrappers (including two probes), with exact reviewed signatures. Public definitions are not caller-accessible. No fixture guard removed, canonical guard replaced, or production migration prepared.

| Family | Private | Public |
| --- | ---: | ---: |
| transfer | 5 | 7 |
| cleanup | 4 | 4 |
| lifecycle | 5 | 5 |
| multipart | 5 | 5 |
| multipart-cleanup | 5 | 5 |
| output-transfer | 4 | 4 |
| released-output | 2 | 2 |
| staff-multipart | 5 | 5 |
| staff-output | 2 | 2 |

## General and specific logic

- Source-derived private bodies check original machine purpose before operation-specific context binding and delegate to canonical business logic. Public invokers remain installer-owned; private operations have dedicated purpose owners. Empty search paths retained; no new caller EXECUTE, schema USAGE or role membership. Original user token verification, request-local context restoration on success/error, actual ownership and transitive authorization require later review.
- Nine-column multipart ledger SELECT and one read policy for transfer owner only; no direct relation writes. 33 additional canonical EXECUTE dependencies (24 transfer, nine cleanup), beyond prior three binding dependencies and identity grants. These include canonical mutations, so they are not proof of safe runtime capability. No broad grants, canonical owner changes, or adapter replacements.
- Fixed signature/security/ACL checks and bounded effective six-role dependency checks; prior data matrix assertions reused with ledger row. Empty registry, no authenticator membership, hook invocation disabled. Actual pre-state snapshots, defaults, event triggers, complete privileges and serving configuration still required. Assertions untested and may reject hosted PUBLIC privileges; do not weaken merely to pass.

## Architecture

```mermaid
flowchart TD
 W[Future verified Worker] -. caller access withheld .-> P[39 inactive public wrappers]
 P --> T[28 private transfer operations]
 P --> C[9 private cleanup operations]
 T --> B[Private bindings]
 C --> G[Cleanup guard]
 B --> D[Existing canonical domain]
 G --> D
 D -. later adapters .-> S[Storage execution]
```

## Specific cause, solution and implementation sequence

Existing canonical functions depend on legacy SQL login checks; copying disposable fixture transactions could change ordinary authorization or expose mutation paths. Separate definitions and exact grants from canonical compatibility and activation. The draft has an unconditional review interlock and ends in ROLLBACK.

1. Resolve earlier preflight, foundation, guard, hook and binding reviews; privately establish actual exposure, issuer, recovery, target and provenance evidence. Earlier drafts not installed.
2. Review canonical bodies, exact ACL deltas, transitive dependencies, original user/machine context and all legacy paths before approved migration.
3. Prepare four canonical compatibility adapters against actual prior definitions, preserve legacy branches, owners and ACLs. No live replacement now.
4. For independently verified never-activated state, plan RESTRICT drop of 39 wrapper signatures before 37 private signatures, remove added ledger policy and revoke only recorded new grants. Preserve shared and prior grants. No cascade, data deletion or executable rollback supplied here.
5. Separately approve actual signed issuance, caller grants, isolated trial, independent witness, all-path fencing/cessation and resource evidence. Unknown remote effects remain quarantined. No production activation before prerequisites.

Existing UI and filename privacy unchanged; no user manual change. New draft untested, no CI/manual tests, SQL execution, live mutation, deployment or merge. L0 historical local pass; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
