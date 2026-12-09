# Machine identity consolidated acceptance and operator evidence handoff — 13D7H

Date: 2026-12-09. **LOCAL CANDIDATE ACCEPTED; HOSTED MIGRATION AND ACTIVATION NOT APPROVED.** This document is an evidence and decision checklist, not a production migration, deployment instruction or authorization to provision resources. Local acceptance applies to the named commit and fixture scope only.

## 1. Immutable local evidence

Reviewed branch head 0965127be283be7b84192353b43c7ea21e019bb0. All workflows passed: [Backend CI 48247855388](https://github.com/georgekarlr/talaworks-backend/actions/runs/48247855388), [Workers compatibility 48247855398](https://github.com/georgekarlr/talaworks-backend/actions/runs/48247855398), [Storage SQL boundary 48247855464](https://github.com/georgekarlr/talaworks-backend/actions/runs/48247855464). The SQL run's real-d2-domain job 148110683241 and isolated-postgres job 148110683448 both completed successfully. Logs explicitly confirm the following markers, not merely a passing workflow status:

| Evidence | Scope |
| --- | --- |
| ATTACHMENT HTTP SQL BOUNDARY FIXTURE PASSED | Isolated initial boundary |
| PURPOSE-SEPARATED MACHINE OWNERS FIXTURE PASSED | Four restricted non-login owners; selected role denial |
| EXACT MACHINE PRIVILEGE MATRIX FIXTURE PASSED | 39 public signatures, 45 private functions, 38 direct dependencies; five rollback-only drift cases |
| EXACT MACHINE DATA PRIVILEGE MATRIX AND DISABLED INSTALLATION PASSED | 16 read-policy expectations across nine relations, seven inspected roles, ten rollback-only drift cases |
| MACHINE TOKEN HOOK FIXTURE PASSED | Synthetic issuance and ordinary claim preservation; not actual signed Auth issuance |
| REAL D2 HTTP STORAGE DOMAIN FIXTURE PASSED | Real versioned domain SQL in disposable PostgreSQL; applicant/staff multipart, single cleanup, multipart recovery and finalization recovery, lifecycle, staff single transfer, staff output, released output and committed multipart cleanup markers also observed |

Acceptance boundaries: fixed source-derived allowlists within inspected schemas and roles; no live data, live signed tokens or external storage operations. Local auth.jwt stand-in is not hosted Auth. Direct grants and bounded lexical dependencies do not establish complete transitive authorization; canonical owner privileges and body compatibility remain subject to review. Existing ordinary Auth contract and UI remain unchanged. No user manual update needed. Frontend lockfile/release evidence remains separate.

## 2. Before and after / decision

Before: purpose-separated owner, function privilege and data privilege tests implemented; final CI outstanding. After: exact local evidence verified; one consolidated readiness decision and private operator evidence checklist. Retain the existing Pages/API/Supabase/B2 architecture and existing user design. Do not add synthetic trust roots or repeatedly restate unchanged hosted findings. Proceed with evidence gathering, not live mutation.

The candidate public machine surface is 29 transfer and 10 cleanup signatures. Four restricted owners separate transfer, cleanup, shared identity validation, and issuance. Existing canonical owner privileges are unchanged. Earlier hosted bounded catalog results: 37 ordinary public wrappers match reviewed signature and browser execution checks; 37 of 38 candidate direct dependencies present; machine roles/registry not established. Retrieved hosted Worker module differed from the reviewed CI bundle, and settings versus version metadata differed. These are dated observations, not newly reverified effective configuration.

## 3. Gate ledger and accountable evidence

| Gate | Disposition | Evidence needed to change disposition |
| --- | --- | --- |
| L0 | PASS, local only | Preserve immutable commit, SQL logs, reviewed artifact and test scope |
| H1 | PARTIAL | Version-specific serving provenance and rollback bundle, effective routes/gates/bindings, exact DB and B2 boundary, actual backup and role baseline |
| H2 | OPEN | Independently administered witness/anchor with demonstrated non-common restore protection and exclusive writer assumptions |
| H3 | BLOCKED | All-path durable execution authorization and actual external terminal execution proof; unknown operations remain quarantined |
| H4 | OPEN | Hosted isolate memory, CPU, latency, subrequests and slow-client measurements within separately approved workload limits |
| H5 | PARTIAL | Full canonical body/owner/privilege review, ordinary Auth parity, actual signed machine claim/role/session checks, distinct cleanup scope |
| H6 | NOT AUTHORIZED | Named isolated synthetic target, budget and traffic limits, operator-approved rollback, separate approval |
| H7 | NOT ACCEPTED | All applicable earlier gates plus immutable reviewed release parity and final approval |

No percentage-based readiness claim: an unresolved hard blocker outweighs the number of passing local tests.

## 4. Operator evidence checklist (private, sanitized)

Record observation time, source, evidence reference and outcome for each item. Mark unknown, unavailable or not applicable explicitly; never assume missing metadata is proof of safety. Full identifiers, deployment contents, exact ACL snapshots and account details belong in an authorized private record, not public Git. Do not paste passwords, tokens, signing keys, application keys, recovery codes, customer files or business data into chat or repository.

A. Cloudflare: confirm active API Worker version(s) and traffic allocation, reviewed source/bundle association, effective runtime flags, configured route/service/DO bindings by type, alternate/historical execution paths, rollback version availability. Compare immutable content with corresponding reviewed artifact (not unrelated newest build); reconcile settings/version discrepancy. Do not redeploy to manufacture parity.

B. Supabase Auth and recovery: confirm correct configured project; current plan and available backup/PITR recovery points, retention and restore scope, ability to restore to a separate isolated project, latest verified restore evidence if available; current Auth hook enabled state and function identity only, JWT signing algorithm/profile (no key material), token/session lifetime configuration, ordinary login/refresh behavior baseline, Data API exposed schemas, password-protection entitlement. A healthy project does not prove backup or Auth compatibility. Earlier connector access did not expose these management-plane inventories.

C. B2: confirm target account/bucket association privately, bucket private status, object version/retention and lifecycle settings, transfer and cleanup key capability scopes without key values, independently administered restore/credential scope, and any official provider guarantee for termination of already accepted mutations and multipart finalization. If guarantee cannot be established, explicitly record not proven. Object absence, timeout, abort, revoking a credential or an expired lease alone do not prove cessation.

D. Independent recovery boundary: identify prospective administrative owner, credential/restore separation from operational stores, write authorization and conditional advance semantics, retention/recovery plan and failure-domain review. No product selected, account provisioned or independence inferred from separate local SQLite records.

E. Review authorization: identify who may approve schema-only disabled installation, Auth/credential changes, isolated hosted trial, budget, rollback and eventual release. Each decision is separate and scoped. No implicit approval inferred from completion of this checklist or from routine development continuation.

## 5. Production migration readiness and rollback contract

```mermaid
flowchart TD
 L[Validated disposable SQL and Worker evidence] --> P[Private hosted provenance and dependency baseline]
 P --> D[Reviewed production-specific migration and rollback]
 D --> A{Separate disabled installation approval}
 A -->|Not approved| X[Stop without live changes]
 A -->|Approved| I[Disabled registry and exact privileges]
 I --> H{Separate Auth and trial approval}
 H -->|Not approved| X
 H -->|Approved| T[Isolated synthetic signed identity and recovery trial]
 T --> R{All applicable release gates satisfied}
 R -->|No| Q[Keep capabilities disabled and uncertain work quarantined]
 R -->|Yes, separately approved| S[Reviewed release decision]
```

Specific cause: disposable fixture SQL intentionally starts from a known schema, local roles and empty machine registry, while hosted canonical functions, role grants, active user traffic, hook settings and backups may differ. Copying the fixture would risk broadening permissions or breaking existing authorization. Specific solution: derive a production-specific change only from an immutable private baseline and reviewed dependency closure, with explicit preconditions and phase-specific rollback.

1. Freeze private expected canonical definitions, exact signatures, owners, search paths, grants, role graph, RLS policies, exposed schemas and ordinary user/historical login behavior. Review four canonical guard replacements and all indirect authorization paths, including non-function dependencies. Do not generate grants from the 109-candidate lexical graph.
2. Prepare separately reviewed migration/rollback artifacts. Fail closed on any mismatched prerequisite before writing. New purpose roles and owners are restricted/non-login; no machine caller owner membership, no blanket service role or historical-role reuse. Preserve ordinary public wrappers and their grants. Keep new registry empty, default disabled, no machine credentials, no Auth hook registration, no production route/capability exposure. Existing ordinary hosted gates remain as reviewed; do not copy fixture-wide gate-off assumption.
3. Rehearse exact candidate and rollback in a disposable copy with authorized sanitized schema only. Compare complete pre/post privilege and policy snapshots, reject unexpected direct/inherited grants, verify ordinary and historical denial/allow contracts and expected security adviser differences. Installation alone is not operational acceptance.
4. Obtain separate approval before disabled installation on any hosted target. Independently confirm backup and rollback evidence, target identity, preconditions, and operator review. Stop on drift, incomplete backup evidence, unreviewed hook or deployment mismatch.
5. Obtain separate approval before any Auth hook/subject/credential setup or signed issuance trial. Verify ordinary Auth unchanged and purpose-specific role isolation, exact claims/session and bounded lifetime, canonical scope and denial paths. Never widen global session policy merely to meet the machine contract.
6. Require H2–H4 evidence before allowing remote storage operations. Unknown effects remain quarantined with durable pending evidence; no capacity release until independently established terminal execution. No real user files in an isolated trial.
7. Phase-specific rollback: stop new work, disable new capability and registry, preserve pending evidence and quarantine; revoke dedicated identities only under approved procedure, restore exact prior hook/settings; do not drop new objects/grants until dependency and retention checks allow. No destructive cascade, blind backup restore into live production, or retry/release of uncertain execution. Verify ordinary Auth/RPC behavior after rollback.

## 6. Next decision

13D7I is an **operator evidence intake and provenance reconciliation checkpoint**, not another automatic implementation step. Required first evidence: read-only Cloudflare serving version/rollback provenance, Supabase Auth and recovery metadata, sanitized B2 configuration and provider terminal semantics. Use available authorized read-only connectors where they actually expose the required metadata; otherwise obtain it from the operator. Reverify stale observations only where relevant. Do not create another milestone claiming new acceptance until evidence changes the gate disposition. No production migration generated or executed in 13D7H. No provider changes, credentials, subscription changes, UI changes, deployment or merge.

### 13D7I — partial operator evidence intake — 2026-12-09
13D7H e89c9c8a006d06f37b429165799a164a94d92c69 passed Backend CI 48248482448, Workers 48248482526 and SQL 48248482519. See [operator evidence intake](hosted-operator-evidence-13d7i.md). Read-only Cloudflare history confirms one listed serving version, preceding version reference present, but source parity and effective flags unresolved. Supabase healthy metadata and 44 migration history entries returned; Auth and backup inventory unavailable. No new B2 or independent witness evidence. No gate advanced; further progress requires actual operator evidence, not synthetic milestones. No production mutation, UI/manual change or deployment.
