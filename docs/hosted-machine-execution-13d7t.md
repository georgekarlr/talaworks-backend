# 13D7T — distributed hosted transfer execution composition

2026-12-09. Production target only; source implementation, no separate environment, CI, routine tests, builds or live verification. Predecessor 13D7S 3ac8b1455dc9fd2b4fe6c55707bd3c2aa02327db. This candidate is not registered, deployed or accepted.

## Goals, decisions and before/after

Before: independent hosted transfer runtime and existing distributed admission candidate; the only complete example of bridge composition is synthetic. After: [hosted transfer edge composition](../src/workers/hosted-transfer-edge.ts) connects the actual purpose-specific runtime factory, HTTP application adapter, edge dispatcher and distributed admission lifecycle through a mandatory private execution-broker port. No synthetic settlement or default fetch fallback. The actual hosted broker and host-specific bridge remain outstanding; the module is not a complete serving application.

## General and specific logic

- Configuration-only construction uses a denied outbound transport to obtain existing runtime feature flags for internal edge admission. No capabilities discovery endpoint is registered. The configured project and publishable key must match the ordinary application config. Transfer credentials remain server-owned.
- The existing edge validates the exact route/framing, verifies actor/session, limits local and distributed admission, and pins the active lease. The new composition refuses missing/mismatched/expired leases and uses the exact route and actor scope. No local-classified route executes in this candidate (including local write commands); they need separately classified execution/admission coverage before full route parity.
- The required private broker opens one scoped execution callback. The runtime and application composition are created within that callback with the broker's scoped outbound transport, never the global fetch. The internal host bridge must use that same transport for application outbound work and preserve actor continuity. The callback refuses a second entry or calls after its scope closes; no automatic retry or provider credentials in a public payload.
- Existing distributed admission retains its independent settlement requirement and bounded response collection. A returned response, timeout, local latch, token validity or transport cancellation does not prove remote execution has ceased. The broker port must implement durable per-call intent, current authority/epoch and fence checks, serialized dispatch vs recovery freeze, and independent evidence; this source does not implement those hosted guarantees. No synthetic broker is reused for real effects.
- The broker interface is an internal server-owned contract, not an HTTP proxy or authorization token. The host bridge and broker must be co-designed so that an old runtime/route cannot bypass either. Cleanup still requires separate distributed admission and explicit private operator invocation; no cleanup credentials are introduced here.

## Architecture

```mermaid
flowchart TD
 A[Existing authenticated storage route] --> B[Storage edge policy]
 B --> C[Distributed authority and admission lifecycle]
 C --> D[Private execution broker port]
 D --> E[Request-scoped hosted transfer runtime]
 E --> F[Existing HTTP storage application adapter]
 F --> G[Host-specific bridge port]
 G --> H[Scoped RPC and storage transport]
 H -. independent evidence .-> C
 X[Local-classified storage paths] --> Y[Unavailable in this candidate]
```

## Specific cause and solution

Simply attaching a configured machine runtime to the public Worker would bypass the required execution barrier. The composition makes the distributed lease and broker mandatory for the read/write routes it covers and supplies a scoped transport rather than a raw provider fetch. Local scope closure is defense in depth only. No claim of durable fencing, terminal provider execution, cross-Worker credential isolation or production readiness is made.

## Implementation sequence

1. Compose existing transfer runtime and application adapter with edge and distributed admission (this increment). Do not import this module into the current serving entrypoint.
2. Implement the private host-specific application bridge, exact normalized request/actor continuity and outbound port. Finish the hosted durable broker and independent proof interfaces, not synthetic effects.
3. Complete classification of currently local routes, and dedicated cleanup admission and operator invocation, ensuring no alternate credential or mutation path.
4. Complete hosted signed machine/session lifecycle and resource policy. Keep incomplete authorization and recovery boundaries inactive; product testing deferred to the finished-product checkpoint in the existing production target.
5. Update technical documentation as implementation progresses. Existing UI design, filename privacy, app behavior and user manual unchanged.

No new package, migration, credential, infrastructure, runtime registration, gate change, deployment, CI/test/build or live verification. Source untested. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
