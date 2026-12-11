# Direct user storage domain adapters

## Goals and decisions
Consolidate the user-session domain repository portion of the canonical storage runtime on stage-1. Reuse the existing reservation, lifecycle, output and page projections. Keep a separate injected-port composition rather than importing historical machine login or provider configuration. No live route, deployment, database change or testing.

## Cause and before/after
Previously the real-user transport had a fixed operation inventory but no matching domain repository composition on stage-1. The historical draft repositories expose legacy direct claim, record and commit methods that the user client deliberately rejects. This increment retains only the domain operations with corresponding fixed wrappers: applicant reservation/target, output reservation, file lifecycle, staff output page/command, released output page/target. Internal download targets are not UI DTOs. Shared request scope pins the expected actor/session and immutable destination manifest, rechecks the session before each call and rejects overlapping calls or aborted requests. Existing SQL repository behavior is retained while its existing response validation is reused.

## Architecture
```mermaid
flowchart LR
 A[Future authorized request] --> S[Shared repository scope]
 S --> R[Domain adapters]
 R --> P[Injected fixed user storage port]
 R --> V[Existing response projections]
 P -. future integration .-> D[Closed database wrappers]
```

## Implementation sequence
1. Extract existing reservation/lifecycle response projection reuse.
2. Add shared scope and narrow repositories for supported domain operations.
3. Compose a request-local domain runtime, unmounted, with injected port only.
4. Next reconcile scope-resolution, recovery and canonical single/multipart transfer interfaces; preserve the existing authorization and storage separation. Do not route legacy direct claim/record/commit through this composition.
5. Integrate remaining product source and perform final consolidated testing.

## UI
Adapt existing attachment, staff output and Capacity & Billing UI when connected. No UI or manual change in this increment; no filenames or internal download targets are surfaced.

## Limitations
No tests, CI or builds initiated. This is source-level domain composition, not a full binary transfer runtime, authorization proof of live database permissions, provider setup or production activation. The injected port must be bound to the same verified request by future integration. The current schema dependencies and actual runtime behavior are not verified.
