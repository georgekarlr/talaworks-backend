# Direct metadata and storage serving composition

## Goal and decisions
Finish the inactive source composition for existing storage routes with the current user-session model. Reuse existing page and file contracts, existing UI and no new public route. Separate metadata from provider access. Cancellation remains off unless a trusted release decision confirms the compatible cancel-only database contract; no deletion, provider cleanup or live migration.

## Cause / before and after
Before: the normalized binary/domain adapter rejected metadata, status and removal routes; the admission broker, scope selector and API adapter were independent. After: metadata has its own exact route and bounded response projections, cancellation is explicitly gated, and an unregistered serving factory composes exact route feature gates, CORS, request framing, initial rate/session verification, admission, normalization, authoritative destination scope and the transfer/download adapter. Only the selected destination IDs can be passed to the injected reader. Metadata requires no destination lookup or provider reader. Original historical cancel-only SQL is separated from accounting/retention trigger changes; it retains the inactive guard. The SQL is source, not installed behavior.

## Architecture
```mermaid
flowchart TD
 R[Existing storage route] --> E[Feature and origin checks]
 E --> A[Rate / user verification / local admission]
 A --> N[Bounded request normalization]
 N --> M[Metadata / fixed caller RPC]
 N --> S[Authoritative destination selection]
 S --> T[Existing transfer runtime and verified read]
 M --> O[Bounded private response]
 T --> O
```

## Specific logic and steps
1. Preserve historical cancellation-only predicate, status/page projection functions and applicant/output cancellation definitions from 13D20D. No quota/retention trigger changes copied in this increment. Their prerequisites and transactional integration remain unresolved.
2. Reuse existing draft/submitted page validators. Reject inconsistent status, reservation, slot and response fields; cap the legacy whole status at 1000 items and prefer bounded pages. Refuse eligibility to remove attempted/committed files. Cancellation requires exact confirmation/revision, the compatible closed contract and an internal release decision; never treat a removal request as provider deletion.
3. Compose route/method/feature and CORS checks, initial local admission and verified session, existing broker and normalized request dispatch. Trusted injected ports must bind to the same caller/actor/deadline, enforce fixed RPC and provider destinations, and independently verify current access. The composition does not construct a live gateway or retrieve credentials. Only an internal runtime factory may provide readers. The initial verification guard is cooperative; it is not a measured distributed concurrency limit.
4. Next reconcile concrete source-only port wiring, canonical SQL dependency ordering and actual response contracts. Do not mount this factory or advertise capabilities yet. Existing 10 MiB ceiling, metadata whole-list bounds, broker error mapping, runtime/provider response verification and recovery still require consolidated verification.
5. Complete remaining frontend and product implementation before final testing and corrections.

## UI and manual
Use existing attachment pages, status messages and cancellation confirmation. No filename exposure, new UI, user guide change or live user-visible behavior.

## Limitations
No build, tests, CI, migration, provider operations, credential changes or deployment. The factory remains unregistered; injected port integrity, database compatibility, source type correctness, response behavior and live cancellation rules are unverified. Legacy SQL must not be assumed to enforce cancellation-only behavior. Actual release remains separate.
