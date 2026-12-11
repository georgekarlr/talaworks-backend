# Closed D3 recovery job discovery and pre-use continuation

## Goals / decisions
Provide an authorized metadata-only queue for current owners and assigned operators, and one fresh owner-confirmed window per phase for expired unused approvals. Never reset an opened inspection or spent removal; record an explicit held status instead. No automatic retry, absence-only settlement, or new deletion operation.

## Before / after and cause
Previously exact job IDs were required but no page exposed them; expired unused approvals permanently stranded work. New bounded organization page finds unmatched spends and approved jobs, while an immutable renewal record supplies an effective expiration for the existing open/observe or target/terminal functions. The original approval, freeze, assertion and spend records are retained unchanged.

## Architecture
```mermaid
flowchart LR
 P[Authorized organization recovery page] --> U[Expired unused approval]
 P --> X[Opened inspection or spent removal]
 U --> A[Explicit owner renewal]
 A --> W[One fresh nine-minute window]
 X --> H[Unconfirmed-held: no retry or release]
```

## Specific logic
1. Add immutable private RLS renewal relation, unique job/phase; deny inserts while under review. Existing recovery and removal gates remain hard-off. Original approvals and freeze retained; no replacement or operator change. Current owner and designated operator roles and exact pending operation rechecked through existing scope. Require expired original approval and no prior renewal; inspection must not have opened, removal must not have spent. Nine-minute fresh window. Existing locks serialize renewal/open/spend. Effective expiry applies to subsequent original operations, never to previously opened/spent attempts. New logical rows remain metered; proposed 76 tables / 63 metered / five reserves.
2. Organization-scoped cursor page, limit 1..10, sorted by attempt UUID, only unmatched spends. Current organization owner can discover unapproved attempts and own approved jobs; designated operator requires current group Owner/Manager and step assignment and matching current organization owner. No raw provider identity, content, names or evidence. Page status distinguishes awaiting approval, approved, expired, inspection unconfirmed, observed, removal approved/expired/unconfirmed, removed. Renewal flag is advisory, all operations reauthorize. Terminal status requires settled reserve. No absence inference. Already-acknowledged unpublished attempts, owner-change stranded jobs, and jobs outside active groups remain outside this queue.
3. Three fixed signed operations recoveryJobs, recoveryRenew, removalRenew; 30 total. Separate inspection /jobs/page and /jobs/{jobId}/renew, cleanup /jobs/{jobId}/removal-renew. POST exact JSON, confirmation true for renewal, page limit/cursor for discovery. No provider lane or provider credentials on any new route. Page result max 8 KiB; other operator commands remain 4 KiB. No new grant or mount. Existing ordinary storage policy untouched.
4. Uncertain removal reconciliation is **status-only** here: a durable spend without terminal evidence remains removal-unconfirmed-held even after expiry. No repeat deletion or capacity credit. Opened inspections without evidence remain inspection-unconfirmed-held. Follow-on reviewed evidence-only continuation and provider-quiescence policy are still needed for these cases; no assertion that this fully resolves them.
5. Next: reviewed continuation for already-opened inspections and ambiguous deletion evidence, unfinished-session cleanup, committed-attachment lifecycle, workflow admission/owner configuration and frontend, then consolidated testing.

## UI / limitations
Reuse existing design later; no current UI/manual change or filename. No tests, CI, builds, migration execution, grants, credential acquisition, provider calls, deletion, deployment or new branch. SQL/TS compatibility, exact role and dependency semantics, local admission, response bounds and concurrent behavior unverified. All new operations remain inactive. Actual provider quiescence and safe post-spend terminal reconciliation remain open.
