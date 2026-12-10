# 13D18 — simpler distributed storage execution

## Decisions and goal

One shared PostgreSQL database; ordinary user JWT, organization permissions and RLS. Pay-as-you-go infrastructure: no provider billing, usage or plan-limit checks; no backups, isolated database or CI. Retain application-level organization and file quota accounting and request payload/deadline protections. No machine login. The existing durable storage attempt and dispatch records are the authority for one-use provider writes, not an additional global Durable Object request lease.

## Before and after

Before: the dormant private singleton admission worker serializes all requests, including reads, and adds a durable observe call before every external request. An uncertain request could permanently block the whole slot. After: the unregistered user-session serving composition has a separate request-local capability and bounded transport per admitted request, plus existing application rate limiting, local memory/concurrency safeguards and PostgreSQL transactional attempt/spend checks. Unrelated organizations no longer depend on the same singleton request slot. No new Durable Objects are provisioned. The existing initialized private object and its history remain unchanged and unbound.

A local request capability is not a durable fence, and does not prove remote termination. The database still records a one-use spend before provider mutation, holds unknown results and verifies positive provider evidence before publication. Failed or timed-out operations are not replayed; if evidence recording cannot complete, the original spend remains charged. New work is governed by existing tenant quota and attempt budget rules, not inferred from an expired Worker request. The short global database capacity lock remains because aggregate held budgets and historical cleanup code depend on it. Add a partial covering index for held attempts, improving global/destination count and sum query paths without changing semantics. No throughput claim or query-plan benchmark. The existing per-isolate guards and fixed manifest ceiling remain; revisit as actual application scale requires.

## Architecture

```mermaid
flowchart LR
 A[Authenticated users] --> W[Cloudflare request-local execution]
 W --> R[Real user RPC / RLS]
 R --> L[PostgreSQL durable attempt and one-use spend ledger]
 W --> B[Private B2]
 R --> Q[Organization quota counter]
 L --> C[Short application held-capacity transaction]
 B --> E[Provider evidence]
 E --> R
```

## Specific implementation

1. Reuse the exact outbound destination and RPC policy. No password token/JWKS lane in the new broker; real-user bearer pinned on identity and signed RPC calls.
2. Bind a request-local capability to the verified actor/session, exact route and normalized authorization, with bounded sequential outbound responses and deadline; close it after collecting the application response. Never send another provider mutation on an uncertain acknowledgment. Existing local per-isolate guards are retained for memory safety, not a platform usage check.
3. Compose the new user-session runtime with the existing native application bridge and edge request normalization, direct API and capability projection. Retain removal denial until cleanup is designed. No machine or singleton DO configuration required by the new binding reader.
4. Install one held-attempt partial covering index. Existing reservation indexes already cover active destination filters.
5. Next integrate real B2 destinations, secure signing key, exact RPC permissions and payment-confirmed entitlement/lifecycle reservations. Complete production cutover, then test the finished product. No serving activation here.

## UI

No layout, filename visibility, user-facing behavior or user manual change. Future integration will adapt existing UI. Source candidate remains unregistered, actual provider operations unavailable, and no credentials were provisioned. Existing PostgreSQL global capacity lock is a remaining performance constraint. Runtime behavior, cancellation and provider evidence path remain untested. No builds, CI, tests, backup, billing/usage checks or post-migration verification.
