# Closed D3 multipart HTTP serving and capacity alignment

## Goals / decisions
Connect the existing signed multipart runtime to the shared worker admission composition. Explicit trusted multipartCandidateReviewed opt-in (default false) in addition to existing candidateReviewed, and existing hard-false DB multipart gate for new larger reservations. Keep existing committed read paths at the already established 10 MiB staged-object verifier limit, independently of future upload disablement. No new route registration, grant or activation.

## Before / after and cause
The previous multipart runtime was unmounted and the reservation/read projections were capped at 5,000,000 bytes. The new exact multipart routes, route-specific proof/provider lane policies, public progress envelope, and guarded reservation ceiling make the source composition consistent through 10,485,760 bytes. Single claim, transfer and response behavior retain the 5,000,000-byte bound. Existing cancelled reservations now fail destination discovery directly.

## Architecture
```mermaid
flowchart LR
 C[Candidate multipart HTTP request] --> A[Shared admission and verified session]
 A --> W[Owned multipart runtime]
 W --> S[Fixed per-route signed operations]
 W --> B[Restricted provider calls]
 S --> P[Progress or verified receipt]
 B --> P
```

## General and specific logic
- Nested field path already defined. Under /attachment-reservations/{reservationId}/multipart use POST begin, GET /{sessionId} status, POST /{sessionId}/parts/{1 or 2}, POST /{sessionId}/finish, POST /{sessionId}/commit. All require original post-reservation visit, step and unit revision headers. Begin/finish/commit empty POST, status bodyless GET, part exact octet-stream length 1..8,388,608; canonical runtime derives offset/expected length/hash. No extra browser provider metadata.
- Public progress envelope contains progress (existing geometry and confirmed counts), unresolvedSequence (null or sequence 1..4), providerFinished boolean and dispatchable boolean. Never serialize internal provider ID/generation/claim. Finish with unresolved spend reports the blocked projection rather than writing again. A lost response still returns sanitized error; status may subsequently show unresolved work if original authorization/expiry permits. Exact published receipt GET remains separate. No automatic retries.
- Each route has exact signed operation inventory. Status no provider, start only bounded scoped start/list/auth/bucket operations, part only scoped list/part URL/upload, finish only scoped list/finish, commit only authorized exact readback; inner adapter verifies exact scope and single mutation after spend. Existing broker 8/2/64/120s bounds retained; fixed transport 12 calls and 10s per call unchanged (commit uses 6 signed calls including resolver). All calls sequential. No cleanup/deletion/general proxy.
- New reservation cap 10 MiB only if trusted worker opt-in AND SQL multipart gate, otherwise 5 MB. SQL checks under common budget lock. Previously committed pages, receipts and downloads can represent up to 10 MiB under existing authorization and read/receipt gates; disabling new multipart uploads must not itself remove old files. Shared download hash/length verification already supports 10 MiB. No changes to physical charge, reserve sizing or schema inventory (69 tables, 56 metered, five reserves, private evidence view).
- Existing D2 policy unchanged; combined broker recognizes all exact D3 routes via existing workflowAttachmentRoute. No UI or capability advertisement added.

## Implementation sequence
1. Add inactive reserve cap reconciliation and cancelled resolver check.
2. Add public progress projection and reconcile existing page/receipt/read contracts.
3. Add exact multipart HTTP plan and route-specific proof/provider restrictions, integrate existing serving factory with second opt-in.
4. Complete verified recovery and removal, workflow admission/owner configuration, frontend integration and trusted production composition. Consolidated tests and corrections after product source completion.

## UI and limitations
Existing UI and manual unchanged; no filenames. No tests, CI, builds, migration execution, grants, credentials, live provider requests or deployments initiated. Source only, unverified SQL/TS/browser framing, provider bounds, dependency order and production registration. Current hard-off gates and revoked wrapper prohibit live operations. Unresolved expired/stale work still requires separate recovery. No new provider entitlement or production capacity claimed.
