# 13D9G — private cleanup and reconciliation

2026-12-10. Predecessor 13D9F 2679d108df5487d0cabca6e6b226c2c556e329e9. Source-only; no Google Drive, CI, tests, builds, live verification, database execution or deployment.

## Goals and decisions

Before: v2 single/multipart publication candidates retained ambiguous operations indefinitely without a private inspection path. After: private one-job-per-attempt freeze, durable positive-observation archive, and separately authorized exact known-generation deletion candidate. Existing canonical removal eligibility remains mandatory. No automatic cleanup or public recovery route, additional infrastructure, filename disclosure or UI change.

## General and specific logic

- Offline approved job binds exact attempt/destination/fingerprint, operator/session, distinct approver, expiry and action; no seed or provisioning endpoint. Reuse pinned signed operator assertion verifier plus mandatory live operator-role callback. SQL also checks live principal and Auth session, exact approved job and active cleanup machine. Assertion consumed once and permanent freeze committed before external I/O. Ordinary dispatch inserts/updates and attempt changes prohibited after freeze, except exact cleanup completion marker. Separate job archive retains positive facts even when ordinary execution is no longer allowed.
- Inspect only one exact unresolved spent/unknown operation. Single write: bounded exact object listing, one matching candidate generation, exact size/account/bucket/name/transport checksum and no unfinished upload; this does NOT establish full SHA-256 or terminal state. Multipart: positive exact start/part/finish evidence using existing cleanup adapter and canonical intent/geometry; absence/mismatch denies. Record observed identity and evidence digest against exact operation. No conversion of unknown to acknowledged, no automatic resume, no release of either hold. Positive observations can assist future reviewed reconciliation, but are not proof of termination.
- Delete only recorded stored generation with all operations acknowledged, existing canonical removal target/key and exact approved destination. Require independent terminal proof bound to exact job/attempt/object/generation/key and valid through release; mandatory trusted verifier port, not implemented external issuer. Spend delete permission once before I/O. Scoped cleanup transport permits bounded read calls and at most one exact delete; no upload, cancel, other mutation, retry or fallback. Reuse exact-generation cleanup adapter. Require actual forwarded delete and positive validated response plus bounded absence; a pre-existing empty listing is insufficient. Recheck same independent proof and live operator, call canonical completion transaction and preserve receipt digest. Physical charge and extra admission hold are released only when canonical release acknowledged and cleaned_at recorded. Published reservation removal still subject to existing draft/reference/authorization rules. No uncertain or unfinished-session cancellation/release.
- Separate cleanup machine, destination credential and configured transfer-key inventory; actual credential isolation, signer and role management, independent barrier/terminal evidence and restore controls remain production blockers. SQL cannot authenticate arbitrary digests and relies on trusted narrow machine composition. Proof digest/expiry retained, underlying independently signed evidence must be durably backed by actual host. Need reviewed effective grants/owners and all alternate legacy cleanup paths removed. Permanent freeze and consumed jobs can reduce availability; no takeover or retry after interruption. Lost deletion/commit acknowledgment leaves job unresolved, even if bytes physically deleted. No receipt replay or lost begin recovery. Source untested.
- SQL draft interlock and rollback retained. Existing production deny boundary unchanged. No new UI or manual change; existing pending/unconfirmed workflow remains as-is.

## Architecture

```mermaid
flowchart TD
 J[Private approved job and live operator] --> F[Atomic attempt freeze]
 F --> I[Read-only positive inspection]
 I --> H[Retain evidence and both holds]
 F --> D[Known generation and canonical removal]
 D --> T[Independent terminal evidence]
 T --> S[Spend exact delete permission]
 S --> B[Positive delete plus bounded absence]
 B --> V[Revalidate terminal evidence]
 V --> C[Canonical capacity release and receipt]
 S -->|Unknown| U[Retain frozen job and holds]
```

## Cause and solution

A missing listing or expired lease cannot prove an ambiguous remote write ended. Separate positive observations from deletion and capacity-release permission. Freeze affected attempt and retain exact evidence; only a known generation with canonical removal and independently defensible terminal barrier may proceed to one exact delete and acknowledged completion.

## Implementation sequence

1. Private approval/operation freeze, evidence archive and narrow machine RPC draft (this increment).
2. Read-only positive inspection and guarded known-generation cleanup composition (this increment).
3. Resolve actual production prerequisites: machine/operator issuance and live roles, narrow SQL ownership/ACL, canonical writer and legacy credential cutover, external terminal proof for destructive release, historical object inventory, reviewed budget/retention and restore policy. Integrate safe serving and capability registration only when enforceable. Do not force activation or claim universal remote cessation.
4. Finish interrupted-job/receipt recovery where justified; otherwise explicitly retain holds and disclose bounded availability. Preserve existing UI and update manual only on changed user workflow.
5. Finished-product testing and bug fixes.

No production route, external provider operations, credential provisioning, SQL application or release performed. Unresolved operations stay frozen; actual evidence backing remains a hard blocker for physical reclamation.
