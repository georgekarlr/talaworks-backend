# Closed D3 evidence-only continuation

## Goals and decisions
Allow one new owner-approved read-only inspection after an original opened inspection expires plus 120 seconds, preserving the original operator/session/assertion and all history. Separately persist positive deletion evidence before final settlement, permitting metadata-only reconciliation if the evidence transaction succeeded but terminal settlement failed. Never retry deletion or infer positive evidence from absence. Same original operator session required; changed or revoked sessions remain held. No activation.

## Before / after and cause
Previously opened jobs could not continue; a failure between positive provider verification and terminal accounting could lose all durable evidence. Add immutable recheck approval/open and positive removal evidence tables. Recheck uses the same read-only scoped provider adapter and original pending operation. The existing terminal command now requires matching durable evidence and no longer requires current approval expiry for settlement. No weakening of original evidence recording expiry or current role checks.

## Architecture
```mermaid
flowchart LR
 I[Opened expired inspection] --> A[Owner approved one recheck]
 A --> R[Same operator and session read-only inspection]
 R --> E[Positive inspection evidence]
 D[Positive deletion and absence] --> J[Durable positive evidence]
 J --> S[Terminal settlement]
 J --> M[Metadata-only continuation]
 M --> S
 U[Unknown deletion with no evidence] --> H[Retain capacity]
```

## Implementation and specific logic
1. Require inactive 76-table prerequisite and empty removal terminal records; add three private immutable RLS relations with deny-insert triggers; meter actual database bytes. Proposed 79 tables, 66 metered, five completion reserves. Preserve all prior freeze/spend/approval history and provider identity.
2. One recheck approval per job, only after original effective expiry plus grace and opened but not evidenced. Revalidate existing owner/operator and exact unresolved operation. New nine-minute window, one recheck open, tied by FK to original session/assertion; original proof path still rejects expired approval. New read-only recheck observation uses existing positive inspection validation. No new provider mutation or retry, no release.
3. Existing removal execution records strict positive evidence after exact deletion and absence check and before terminal transaction, same actor/session/operation/target, while approval remains current. Terminal requires exact recorded evidence. After expiry, explicit settlement can use already recorded evidence and current scope, same original operator session, no provider lane or keys. Idempotent settled readback only after exact terminal/zero hold. Evidence missing after a lost acknowledgment remains held, including already-absent provider objects. No absence-only recovery.
4. Add five signed commands (35 total): recoveryRecheckApprove/Open/Observe, removalEvidence, removalSettle. Three new isolated POST confirmation routes: /jobs/{jobId}/recheck-approve, /recheck, /settle. Recheck only read provider lane, approval and settle no provider access. Existing removal execution adds evidence command. Queue distinguishes removal-evidence-held. Recheck eligibility is checked server-side; detailed eligibility flags remain pending. Ordinary routes unchanged.
5. Next: unfinished-session cancellation and positively identified acknowledged-but-unpublished attempts, committed attachment lifecycle, actual trusted quiescence and least-privilege credentials, workflow admission/owner configuration and frontend, then consolidated testing.

## UI and limitations
No UI/manual change; no filename in application. No tests, CI, builds, live DB migrations, credentials, grants, provider calls, deletions or deployment. Source only; all activation gates remain off. SQL compatibility, concurrency, metering and provider behavior unverified. Recheck only same original session, once; failed recheck, changed sessions, missing positive deletion evidence and stale authority still need reviewed policy. No automatic retry or operational reconciliation claimed.
