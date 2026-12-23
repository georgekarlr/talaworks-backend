# Canonical authorization adapter review — 13D7Q

2026-12-09. **REVIEW DRAFT / NOT EXECUTED.** Prior 13D7P cac04b59f9fac67845ffdeb7c9713fd34d9a5630 is a staged RPC draft. No earlier hosted draft installed. Free-tier production target retained, CI/manual tests deferred.

## Goals, decisions, before/after

Before: four canonical legacy SQL-login authorization guards and reviewed HTTP branches in disposable fixtures. After: [four adapter review definitions](sql/hosted-machine-canonical-adapters-draft.sql) and [restoration review draft](sql/hosted-machine-canonical-adapters-rollback-draft.sql). Extracted actual repository baseline definitions and corresponding fixture replacements at the pinned source commit. Compared the legacy branch text by removing only the identified added HTTP branches/comments and normalizing whitespace for source comparison. All four matched; this is authoring/source comparison, not a runtime test or hosted parity. The older managed-only preflight is NOT the baseline: use later mixed-runtime definition. No live database reads or changes in this increment.

| Canonical signature | Repository baseline | HTTP fixture source |
| --- | --- | --- |
| `tw_identity.attachment_runtime_preflight(uuid[])` | `d2-mixed-runtime-candidate.sql` | `attachment-http-lifecycle-fixture-candidate.sql` |
| `tw_identity.require_bound_storage_cleanup(uuid,text,text)` | `d2-managed-binding-candidate.sql` | `attachment-http-cleanup-fixture-candidate.sql` |
| `tw_identity.require_released_output_runtime()` | `d2-released-output-page-service-candidate.sql` | `attachment-http-released-output-fixture-candidate.sql` |
| `tw_identity.require_staff_output_runtime()` | `d2-staff-output-page-service-candidate.sql` | `attachment-http-staff-output-fixture-candidate.sql` |

## Specific logic and causes

- Runtime preflight: add exact authenticator/transfer role branch to existing private lifecycle helper, which validates original machine claims, destination set and existing gates. Preserve legacy dedicated TLS login, role/permission checks, destination uniqueness and mixed-mode configured destination predicate.
- Bound cleanup: add exact authenticator/cleanup role branch requiring private cleanup machine guard. Both paths still reach the existing cleanup gate lock and destination/fingerprint/mode check. Cleanup remains independent of intake enablement. No weakening legacy TLS or role checks.
- Released output and staff output: accept exact transfer context only into the existing manifest preflight path; retain their respective gates and original legacy login checks. No standalone authorization from the role branch; final preflight remains mandatory.
- Canonical functions remain the same signatures, security definer, return types and volatility. No new canonical owner or ACL changes. Future canonical owners need private schema usage and exact helper execution on lifecycle_preflight and machine_ok respectively. Existing owner/grant baseline and any added grant delta must be privately approved; this draft adds none. If checks fail, stop rather than broaden privileges.
- Exact prior prosrc and identity arguments, language/security/return/volatility checks before replacement; capture selected pg_proc metadata excluding body, then compare exact metadata and expected next body afterwards. This deliberately rejects whitespace drift in hosted prosrc and any metadata difference. Not proof of semantic equivalence, absence of trigger side effects, concurrent DDL safety or all-path authorization. Require private target/installer and accepted snapshot, serialized migration conditions, actual installed ownership/ACL and all dependent function bodies before making an executable artifact. No live names/IDs or snapshots published.
- Both review drafts unconditionally raise and end with ROLLBACK. Restoration requires verified never-activated state and exact installed adapter snapshot; emptiness alone is not proof of never-use. Restores definitions in reverse order without changing owners/grants, dropping objects, or touching business data. Not a backup or operational recovery mechanism. Any separately approved helper grant delta requires separately recorded inverse grant changes.

## Architecture

```mermaid
flowchart TD
 L[Existing restricted SQL login and TLS checks] --> P[Canonical guards]
 H[Future verified HTTP machine context] -. inactive .-> A[Private identity / lifecycle helpers]
 A -. reviewed compatibility branch .-> P
 P --> G[Existing runtime and cleanup gates]
 G --> D[Canonical business operations]
 D -. separate acceptance .-> S[Storage execution]
```

## Implementation sequence

1. Complete exact Data API exposure, preflight and actual hosted baseline review; privately compare four canonical bodies and metadata against repository expectations, reconcile differences rather than overwriting. No live preflight or verification executed here.
2. Review actual canonical owners, exact necessary helper ACL delta, Auth schema policies, installer rights and concurrency conditions. Establish independently recoverable backup/restore, Worker provenance and approved migration/rollback snapshot. Direct production preference does not resolve these.
3. Prepare separately approved versioned migration only when prerequisites satisfied; preserve all ordinary branches and disabled registry, no caller or Auth hook activation. Reject any baseline mismatch. Do not remove the review interlock merely to run the draft.
4. For verified never-activated rollback, compare private installed definition/ACL fingerprint, review dependencies, restore four prior definitions and only previously approved helper grant deltas. Unknown effects require quarantine, not rollback-as-recovery.
5. Next consolidate staged SQL composition/rollback dependencies and resolve actual hosted provider/management evidence; no routine tests now. Actual signed issuance, all-path fencing and provider cessation, witness independence, resource evidence, isolated trial and release remain separate gates.

Existing UI design, filename privacy, application behavior and user manual unchanged. No SQL execution, CI/manual tests, hosted settings, credential creation, merge or deployment. Drafts untested. L0 historical local pass; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
