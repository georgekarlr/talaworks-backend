# D3 durable admission and observation record foundation

## Goals and decisions
Reuse the shared D2 global/destination held-attempt budget rather than adding an independent quota pool. Establish a closed single-dispatch and positive-observation record model for D3. No public claim, spend, observation, provider or recovery operation. Keep all live gates and hard capacity enforcement unchanged.

## Cause / before and after
Before: the shared registry linked workflow reservations to immutable attempt identities, but the existing budget counted D2 only. There was no D3 dispatch/observation relationship. After: the same budget lock and fixed check count every D3 attempt until future verified publication/recovery; a new review-only flag is constrained false. An independent one-operation-per-attempt record and matching positive evidence row are append-only and closed to inserts. No attempt is released merely because an observation exists.

## Architecture
```mermaid
flowchart LR
 D[D2 held attempts] --> B[Existing shared budget lock and check]
 W[D3 attempt identities] --> B
 W --> S[Closed single dispatch record]
 S --> O[Closed positive observation record]
 O -. future verified publication .-> P[Future terminal receipt]
 B --> Q[Global and destination limits]
```

## General and specific logic
- Require exact inactive 61-table pre-state, empty D3 attempt ledger, existing accounting guard, and the original postgres-owned invoker budget function with a restricted existing ACL. Change that function to a fixed definer function under the same owner and preserve its signature and ACL, so historical callers need no direct access to the D3 ledger. This is an explicit source design decision, not a privilege activation. The historical ACL preflight may reject other legitimate private callers; reconcile the actual catalog before installing, rather than broadening rights.
- Count all D3 attempts against the same held count and byte limits (reservation bytes), including uncertain and positively observed attempts. Destination reservation bytes remain charged once under the existing shared destination charge function. No automatic expiry release. Existing D2 held rules remain unchanged.
- Future single-transfer admission is limited to 5,000,000 bytes, consistent with the historical single/multipart split; reservations above that remain without D3 binary admission pending multipart design. The defensive attempt insert guard uses the existing global lock, exact reservation identity, expiry and common budget. It is not a substitute for caller authentication, revision/visibility and ownership checks in a future private transaction. The flag CHECK makes actual attempts unavailable in this candidate.
- One immutable dispatch record per attempt and one immutable positive observation bound by operation/attempt/org/intent digest. Observation generation uniqueness is currently D3-local; cross-domain generation and exact destination binding must be reconciled before enabling any observation. Both tables have a hard-deny INSERT trigger. Absence of positive evidence represents unresolved work; no replay or unknown-to-positive recovery operation is implemented.
- Existing logical meter includes both new record tables; target 63 tables, 51 metered, four completion reserve tables. A dedicated D3 transfer completion reserve, shared provider observation provenance and terminal accounting remain unfinished. No payment changes.

## Implementation sequence
1. Preserve existing D2/D3 attempt and registry history and inspect the original budget function.
2. Add closed source candidate for shared budget accounting, attempt admission guard and immutable single dispatch/observation records. Extend the logical meter without replacing earlier reserve semantics.
3. Reconcile private verified-user claim/spend/observation transactions, global lock ordering, identity/intent binding, provider generation uniqueness and recovery before any gate review.
4. Add D3 publication and transfer completion reserves, sealed-version destination binding and multipart decision. Complete backend/frontend integration before consolidated testing.

## UI and limitations
Reuse existing workflow UI and manual. No filename exposure, new routes or capability activation. No tests, builds, CI, database access, migrations, grants, external provider operations or deployment initiated. Source candidate is unexecuted. Actual owner privileges, ACL preflight, SQL dependencies, concurrency and compatibility remain unverified. No working transfer or positive observation service exists in this increment.
