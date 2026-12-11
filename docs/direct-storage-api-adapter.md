# Direct storage API adapter and verified downloads

## Goals and decisions
Reuse existing storage routes, domain parsers and verified download logic. Add an unregistered Fetch adapter rather than a second public API or a Node response bridge. Keep production dispatch, capabilities, credentials, live storage and database unchanged. Final consolidated verification remains deferred.

## Before / after
Before: the request broker and transfer runtime existed without a normalized HTTP adapter or verified binary response handoff. After: exact framing/query normalization is available; domain intake, reservations, transfer, multipart, staff and released output operations use existing contracts; verified downloads use existing exact-generation integrity checks and a second authorized target lookup. No raw filenames or provider metadata are returned in the download response.

## Architecture
```mermaid
flowchart LR
 R[Future authenticated admitted request] --> N[Bounded normalization]
 N --> A[Inactive storage API adapter]
 A --> D[Existing domain repositories]
 A --> B[Canonical binary runtime]
 A --> V[Verified download / second target lookup]
 V --> H[Private fixed-length response]
```

## General and specific logic
Use the historical normalization source unchanged, with its 16 KiB JSON and 10 MiB binary ceilings, strict header and query validation. Normalize after admission and before adapter dispatch; the adapter expects fixed-length normalized requests. Use one-use body collectors for single and multipart binary requests. Reuse existing multipart progress/geometry and receipt projections; finish output preserves uploadFinished. The injected reader port must resolve only the already-authorized destination subset and use a bounded request transport. Verified download reads exact bytes, checks SHA-256 and obtains the target again before creating a fixed-length attachment response. This is not client delivery proof.

## Implementation sequence
1. Preserve historical framing and query validation plus bounded identity JSON normalization.
2. Add verified download response projection and inactive domain/transfer API adapter.
3. Complete the authorized identity RPC bridge for draft/submitted metadata pages, attachment status and cancellation-only removal; those routes currently deny in this adapter. Keep provider deletion unavailable.
4. Compose the existing admission broker, scope lookup, runtime, normalized request handling, response/error policy and feature capability gates. Reconcile actual database prerequisites and recoveries before enabling any route.
5. Complete frontend and product integration, then perform final testing and corrections.

## UI and manual
Retain the existing environment UI and route contracts; no new UI or filename display. No user manual edit because this increment has no serving behavior change.

## Limitations
No tests, CI, builds, migrations, provider activity or deployments. The adapter is not mounted; initial authentication/rate limit, capability gating, trusted reader injection, edge error/CORS handling and metadata bridge are still needed. Runtime compatibility remains unverified. The existing normalization buffers request bytes before adapter collection; no zero-copy claim.
