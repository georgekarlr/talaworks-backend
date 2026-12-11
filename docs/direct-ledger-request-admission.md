# Direct ledger-backed request admission — stage-1

## Goals and decisions
Use the later 13D18 ledger-backed architecture, rather than restoring the older singleton Durable Object lease or machine authentication. Retain shared PostgreSQL, real user sessions, private storage and existing UI. Implement source-only request-local admission, bounded responses and restricted outbound transports; no binding, new service, provider configuration, database migration or intermediate testing.

## Cause and before / after
Before: stage-1 contained the transfer runtime and destination selector, but no common request admission/transport boundary. The older draft had multiple competing admission architectures and machine-token lanes. After: the new unregistered broker accepts an exact recognized route and a pinned actor/session, revalidates the actual request bearer, bounds local request work, and makes request-owned sequential transports revocable. Its counters are isolate-local, not deployment-wide capacity. The existing canonical SQL attempt/dispatch ledger retains authority over distributed mutation admission and unresolved storage holds; the 13D18 held-attempt index is already present as source. No duplicate global lease system or migration.

## Architecture
```mermaid
flowchart LR
 A[Verified user request] --> E[Local request admission]
 E --> S[Exact route / destination scope]
 S --> R[User storage runtime]
 R --> B[Revocable bounded transport]
 B --> D[Canonical PostgreSQL ledger]
 B --> P[Private object provider]
 D --> H[Authoritative attempt and quota holds]
 P --> V[Existing positive evidence path]
 V --> D
```

## General and specific logic
- Local bounds from the historical design: eight admitted requests including verification, two heavy requests, one admitted request per principal, 64 outbound operations per request and a 120-second request deadline. These are proposed application guardrails, not measured hosted limits or global concurrency promises.
- Exact route/method and trusted API origin; request bearer bound to the verified actor/session, checked again when the runtime requests verification. Identity gateway compatibility accepts its existing redirect:error form and forces manual redirect handling/no-store at the injected transport.
- Separate identity, ordinary user-storage and provider transport lanes. Read classifications cannot authorize provider mutations; domain-only paths cannot access provider transports. Recovery, machine, payment, removal-provider and arbitrary RPC lanes excluded. Existing inner destination/attempt checks must still run. Identity removal RPC is restricted to its existing exact removal route.
- Bounded sequential outbound calls and response collection. Fail closed on malformed, oversized, aborted, redirected or failed transport responses. Preserve bounded 4xx responses for existing error translation. No retry. Close transport scope before returning the bounded application response; cancellation or a local slot release never certifies remote termination, releases durable capacity or erases the spent attempt.
- The broker is not a substitute for edge normalization, initial rate limiting, verified download projection, database permissions, or provider-specific validation. A caller still must supply trustworthy request-bound transports and verification. A callback which ignores cancellation can continue locally after the broker deadline; its admitted transport scope is revoked, but local work termination is not independently established.

## Implementation sequence
1. Preserve historical shared response collector and exact identity RPC inventory.
2. Extract ordinary-user-only outbound policy and adapt the 13D18 local execution scope without introducing a fake durable lease.
3. Compose the admission boundary with the request scope selector, edge request normalization, rate limiter, user runtime and verified download handoff in a later source increment.
4. Complete canonical schema compatibility and positive recovery transport. The existing database capacity lock and unverified held-attempt index remain performance constraints. Do not assume a lost acknowledgment permits re-dispatch.
5. Complete remaining product integration, then final consolidated testing and correction.

## UI and manual
Reuse existing attachment, multipart and Capacity & Billing UI. No user-facing behavior or user manual change in this increment.

## Limitations
No tests, builds, CI, live schema operations, credentials, provider I/O, deployment or new branch initiated. This is unregistered source composition and does not prove deployed distributed limits, actual database capacity enforcement, cancellation effectiveness, provider availability or runtime compatibility.
