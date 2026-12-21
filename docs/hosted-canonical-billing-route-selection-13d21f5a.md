# 13D21F.5A — inactive canonical billing route-selection candidate

## Goals and decisions
Prepare the next integration boundary without treating F.4 as accepted or activating any route. Keep both the current production and compatibility entrypoints unchanged. Reuse the existing Worker, user billing composition, provider webhook composition, direct API and storage policies. No new infrastructure or live secrets. F.5 production mounting remains blocked.

## Before / after
Before: standalone user and provider serving factories have no shared canonical selector. The canonical entrypoint routes storage and capabilities to its existing integration, and delegates ordinary traffic to compatibility. A broad billing namespace intercept could inadvertently swallow legacy frontend contracts.
After: an unmounted selector requires an exact coordinated billing release identifier, explicit billing/API/public review flags, and acceptance/probe modes explicitly false. Both independently constructed server-side serving ports must be present. It recognizes four reviewed user billing routes and one provider webhook route, denies unrecognized reserved billing paths, and never retries a selected lane through another lane or base. No route availability capability is changed.

## Architecture
```mermaid
flowchart TD
 R[Future canonical dispatcher] --> B[Inactive billing selector]
 B -->|ordinary or exact legacy path| C[Existing compatibility and storage policy]
 B -->|billing path| G[Coordinated release and binding interlock]
 G -->|not reviewed or unknown path| X[503 no-store]
 G -->|user| U[Existing F.3 user edge]
 G -->|provider| P[Existing F.4 provider edge]
 U --> S[Existing closed user RPC boundary]
 P --> A[Separate provider admission and settlement]
```

## Specific logic and compatibility inventory
- The current frontend has GET /billing (optional orgId) and POST /billing/custom-quote legacy client contracts. The direct Worker profile does not admit them; the existing compatibility HTTP application has no explicit billing handler. Preserve exact delegation to existing policy, **not** an assertion those endpoints work today. Descendants of these exact paths are not exempted from the new reserved namespace.
- Only exact reviewed route paths enter either serving lane; foreign API origins and malformed reserved routes fail closed. Selected edge handlers retain method/query/CORS/authorization/framing checks and receive the original Request, including raw webhook body. Provider errors do not add browser CORS. No fallback after lane errors.
- Snapshot the trusted deployment review decision and both dispatch functions on construction. Missing ports or missing/wrong gate values deny billing. The future production binding parser must enforce actual separate user/provider signing keys, rate limiter isolation, merchant/project consistency, and independently reviewed runtime readiness. This test selector alone cannot establish any of those.
- Leave the existing capability response unchanged; frontend checkout capability stays false. The canonical capability projection and frontend contract need coordinated review later. No user-facing change, so user manual stays unchanged.

## Provider contract review
PayMongo's published checkout event examples and hosted checkout overview establish the session/payment notification model but do not establish an invariant that every nested payment contains explicit refund and dispute fields. Do not relax F.4 strict evidence requirements or infer absence of a refund/dispute. Public documentation includes both event-envelope examples and a simplified hosted checkout envelope; actual signed test-mode schema compatibility must be verified separately. PayMongo describes finite retry behavior and possible automatic webhook disablement after repeated failures. Preserve local unknown-payment holds and idempotent settlement; a future independently verified reconciliation/recovery policy is required. No merchant requests or credentials were used. References:
- https://docs.paymongo.com/docs/developer-tools-webhooks-events
- https://docs.paymongo.com/docs/payment-channels-hosted-checkout
- https://docs.paymongo.com/docs/developer-tools-retry-logic
- https://docs.paymongo.com/reference/webhook-resource

## Verification and blockers
At review head 549fecb1938836be15917dfcfc11b12da51e781e, local isolated Node 22.16.0 type-stripping harness passed 17/17 tests (7 new selector tests, 10 existing provider tests; zero failed/skipped/cancelled). New module Git blob d78950d200870571715a6f010d4018ceae64db9c and test blob 2f455008ae4b301124a05ba61b8d9512e116e848 matched the repository. Same prior harness substitutions for API_ORIGIN and ApiError, with mocked dispatch/RPC ports. This is not full repository CI, supported runtime acceptance, or database execution.

F.4.1 SQL changes at d62a7ac1df1fe071d4a15f6576d6dc6aa31b0cb5 remain unverified in PostgreSQL. No workflow runs returned for that head (manual dispatch, push or pull request). The new five observed-lock scenarios and sequential fixture remain pending execution. The existing manual workflow trigger policy is unchanged.

## Next implementation sequence
1. Run manual Backend CI and Workers review on review branch; obtain actual F.4.1 SQL sequential/concurrency and full runtime evidence. Address failures rather than bypassing gates.
2. Review isolated test-mode evidence, immutable receipt/entitlement behavior and provider missing-evidence recovery.
3. F.5B: prepare strictly typed server-side binding validation and tests for common release interlock, project and merchant consistency, key/domain isolation and separate admission bindings. No live secret loading.
4. F.5C: review canonical mounting and route precedence against actual compatibility and storage behavior; only after dependencies are verified. Preserve rollback to closed state.
5. F.6 frontend capability, DTO and existing Capacity & Billing UI integration; F.7 consolidated acceptance. No deployment or live payment activation.
