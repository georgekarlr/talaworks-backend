# 13D7U — private hosted application bridge

2026-12-09. Predecessor 13D7T 09c5d9bd822057f21c5c920a43d2b580f3c3514e. Production target only; source implementation, not deployed or activated. Routine CI, tests, builds and live verification deferred to completed-product checkpoint.

## Goals, decisions and before/after

Before: hosted transfer edge required an abstract host bridge and did not carry invocation-local Worker context. After: native Cloudflare Node HTTP bridge reuses the existing application, identity runtime and one-time actor admission; a source-only factory composes them with the existing distributed edge and required broker interface. No new packages, database drivers, infrastructure, public route or frontend design. Existing serving entrypoint unchanged.

## General and specific logic

- [Transfer edge](../src/workers/hosted-transfer-edge.ts) retains one shared local edge guard and accepts invocation-local context as an argument. Dispatch closure is per invocation, not global. Context is never supplied by public headers or payloads.
- [Application bridge](../src/workers/hosted-application-bridge.ts) accepts only normalized, exact distributed storage routes on the canonical API origin, allowed methods, fixed body framing and allowed headers. Reject preexisting internal admission header, malformed actor, consumed/aborted body, origin mismatch and local-classified routes. Reuse existing validation, no second request-body collection.
- Build a request-scoped identity and Node HTTP application using only the broker-provided fetch. Exclude the ordinary sign-in credential service and disable registration, recovery and renewal in this private application. One-time admission binds actor, session, token hash, method and exact target. Existing application rechecks canonical actor/session before storage operations. Revoke ticket even on failure.
- Drain native response inside the broker callback: bounded JSON or exact verified download length; deny redirects, encoding, incorrect length/disposition and other response types. Preserve only fixed internal projection, with no filename labels or arbitrary headers. The outer edge retains its existing independent response projection and settlement requirements. Local response handoff is not proof of remote cessation.
- [Native transfer Worker factory](../src/workers/hosted-transfer-worker.ts) connects the bridge and edge to the existing authority and mandatory broker ports. No default export, registration, capability publication or global fetch fallback. It does not implement actual hosted broker fencing, settlement evidence or recovery.
- Invocation-local server/handler construction and the extra bounded response copy may add CPU and memory overhead. Native handler lifecycle, platform compatibility and hosted resource headroom are unresolved; do not claim readiness or measured performance. Existing response collection is deliberately retained rather than weakening the outer edge.

## Architecture

```mermaid
flowchart TD
 A[Private host invocation] --> B[Shared transfer edge guard]
 B --> C[Distributed admission authority]
 C --> D[Required private broker port]
 D --> E[Request-local native HTTP bridge]
 E --> F[One-time actor ticket and canonical identity]
 F --> G[Existing application and storage runtime]
 G --> H[Broker-scoped outbound transport]
 G --> I[Bounded response handoff]
 I --> B
 B -. independent proof .-> C
```

## Cause and solution

The earlier bridge port could accidentally retain another request's host context, and returning a lazy native response would close the broker callback before body collection. Pass the current invocation context explicitly and drain the response within the scoped callback. Do not mistake this local boundary for atomic hosted fencing. The broker must independently establish durable intent and terminal execution.

## Implementation sequence

1. Extend existing edge to carry invocation-local context and keep shared local admission state (this increment).
2. Implement private native bridge and connect source-only factory (this increment).
3. Implement hosted broker with durable intent/fence/barrier and independent evidence; keep actual provider dispatch unavailable until enforceable prerequisites are satisfied.
4. Complete local-classified route coverage and independent private cleanup invocation.
5. Complete hosted issuance, recovery and resource policy; defer product testing until finished product in existing production target. No removal of SQL interlocks or premature feature activation.
6. Adapt existing application UI, keep filenames hidden and change the user manual only when actual user-facing behavior changes. No UI/manual change in this phase.

No CI, tests, builds, live verification, deployment, migration, new credentials or feature gate change. Source untested. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
