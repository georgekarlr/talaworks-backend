# 13D7S — hosted machine issuance and Worker bindings

2026-12-09. Source implementation on api-first-workers-plan; production-only target, no separate environment, CI, tests or live verification in this increment. Prior 13D7R a5326f8e5af6cfb6a5ffbb8990a5d7c39e7eebcb. No activation or provider resource change.

## Goals, decisions and before/after

Before: existing hosted token provider and HTTP transfer/cleanup runtimes require an injected configuration; the serving Worker remains storage-free. After: three composable internal modules bind the existing provider to purpose-specific Worker environment configuration and the existing runtime factories, without changing the serving entrypoint or capability contract. Reuse the existing Supabase HTTP API, JWT/JWKS verification and private B2 adapters. No new dependencies, database drivers, paid services, mock fallback or provider-specific customer-facing details.

## General and specific logic

- [Machine binding reader](../src/workers/machine-bindings.ts) admits only an explicitly server-chosen transfer or cleanup purpose, exact string flags, canonical configured HTTPS project origin and publishable key. The existing provider validates the selected credentials and subject. Missing or false gates default off; conflicting flags or opposite-purpose credentials deny composition. Probe/acceptance modes cannot use this operational binding path.
- [Transfer factory](../src/workers/hosted-transfer-runtime.ts) composes the existing HTTP storage runtime from trusted review/destination configuration and fixed transfer bindings. It does not accept injected machine configuration, expose a route or turn on features. Existing runtime creates one machine client per request, with user actor/session binding.
- [Cleanup factory](../src/workers/hosted-cleanup-runtime.ts) uses fixed cleanup bindings, the existing cleanup runtime and its distinct transfer inventory checks. No public routing, scheduler or automatic retry; fresh machine client per explicit cleanup invocation.
- The existing hosted provider performs bounded password bootstrap, in-scope refresh single flight, signature/claim verification and denial on uncertain rotation; no new issuance behavior. Request-scoped bootstrap is not a production load/session-accumulation solution. Actual signed custom-role/expiry support remains unresolved.
- Neither configuration validity nor factory construction is readiness. No machine account, issuer pin, hook registration, caller grant, secret provisioning or actual network issuance occurred. Cross-Worker identity separation still depends on independently provisioned subjects and credentials; checking for opposite bindings within one Worker is not a cross-deployment proof.

## Proposed server-only bindings

Each dedicated Worker receives only its own purpose's bindings. These are source contract names, not deployed values.

| Purpose | Binding names |
|---|---|
| Shared | SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY |
| Transfer | TALAWORKS_WORKER_TRANSFER_MACHINE_REVIEWED, TALAWORKS_WORKER_TRANSFER_MACHINE_ISSUANCE_REVIEWED, TALAWORKS_TRANSFER_MACHINE_SUBJECT, TALAWORKS_TRANSFER_MACHINE_EMAIL, TALAWORKS_TRANSFER_MACHINE_PASSWORD |
| Cleanup | TALAWORKS_WORKER_CLEANUP_MACHINE_REVIEWED, TALAWORKS_WORKER_CLEANUP_MACHINE_ISSUANCE_REVIEWED, TALAWORKS_CLEANUP_MACHINE_SUBJECT, TALAWORKS_CLEANUP_MACHINE_EMAIL, TALAWORKS_CLEANUP_MACHINE_PASSWORD |

Both review flags for each purpose default absent/false. Store credentials in protected Worker secret bindings, never Git, Pages client variables, logs or browser. Cleanup-only Worker must not receive transfer credentials; its existing nonsecret inventory contract carries transfer subject/key identifiers only.

## Architecture

```mermaid
flowchart TD
 E[Private transfer Worker bindings] --> T[Transfer config reader]
 C[Private cleanup Worker bindings] --> R[Cleanup config reader]
 T --> S[Existing request-scoped storage runtime]
 R --> X[Existing explicit cleanup runtime]
 S --> M[Transfer-only machine session]
 X --> N[Cleanup-only machine session]
 M -. inactive hosted contract .-> A[Auth and signed JWT]
 N -. inactive hosted contract .-> A
 A --> P[Purpose-specific RPC and canonical authorization]
 P -. separately gated .-> B[Private storage]
```

## Specific cause and solution

The existing factories accept configuration directly; a Worker needs a fixed, server-owned binding boundary so public input or a mixed-purpose environment cannot select a credential. Centralize binding admission and keep transfer/cleanup composition in separate modules. Preserve the existing serving entrypoint and authorization checks; never substitute a privileged API key or advertise storage just because configuration parsed.

## Implementation sequence

1. Add typed purpose-specific binding reader and separate composition factories (this increment).
2. Continue source integration with the distributed admission/execution broker and private cleanup invocation boundary; keep production serving routes unchanged while unfinished.
3. Complete hosted credential/session lifecycle and resource-budget design, keeping machine access disabled until signed issuance, provider behavior, recovery and authorization prerequisites are resolved.
4. At completed-product checkpoint, use the existing production target with the agreed deferred testing workflow. Address actual defects then; no new staging environment. Do not enable an incomplete security boundary or remove draft SQL interlocks.
5. Update the user manual only on actual user-visible changes. Existing slate UI, controls, route contracts, filename privacy and user manual unchanged now.

No CI or tests dispatched, live verification, build, migration, credential creation, deployment, gate change or activation. Source untested. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
