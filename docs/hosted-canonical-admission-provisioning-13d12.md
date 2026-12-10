# 13D12 — private Durable Object provisioning preparation

2026-12-10. Predecessor b0db017a40ec76ea77c2abb0354c5476f6cf45d5. Source-only preparation. No Cloudflare resource, namespace, object, binding, credential, deployment, state seed or production setting created or changed.

## Goals, decisions and before/after

Before: canonical request authority and pinned binding reader existed; no dedicated private host entrypoint or concrete offline initialization plan. After: isolated deny-all host exports only the existing authority class, composable offline generator reuses its exact record serializer, CLI emits a non-secret deployment descriptor and one-time SQL plan. Existing API-only serving entrypoint remains unchanged. The host is a separate proposed Worker, not an existing deployed service. No new route, UI, filename exposure or manual change.

## General and specific logic

The operator must provide a fresh approved host Worker name, explicit Cloudflare physical 64-hex object ID, independent logical UUID, chosen limit (1–2), lease duration (1000–300000 ms), actual initialization timestamp and acknowledgment of a new unused object with no serving or restore. The generator validates the policy using the existing authority's initialCanonicalRequestRecord; it produces no random defaults, credentials, network calls or activation actions. The host descriptor disables workers.dev and preview URLs, has no routes and declares a SQLite class export; it is not a ready-to-run account configuration. The separate future serving descriptor uses one exact cross-Worker binding and both pinned IDs. The existing constructor and binding reader reject alternate physical/logical IDs. The default host fetch always denies; no seed/reset/recovery handler.

Initialize through an administrator-only Cloudflare SQLite management surface, not an app route. Cloudflare documents Durable Objects Data Studio for deployed SQLite SQL storage, requiring Workers Platform Admin; it accepts an object ID or name, bills remote queries, and submits each statement separately. Use the exact physical object ID only; a name must never be used as a runtime fallback. The generated CREATE, trigger and INSERT statements intentionally do not use IF NOT EXISTS, UPSERT, REPLACE, or DELETE. Trigger checks prevent ordinary row deletion and second insertion. Existing persistence uses UPDATE on the single row. The plan is not an atomic multi-statement remote transaction; partial execution or lost acknowledgment blocks activation. Never rerun the plan against an ambiguous object or attempt reset. Administrative DDL/restore can bypass triggers; enforce external exclusive administrative control and an operational restore freeze. An owner must establish fresh namespace/object provenance and actual platform access before seed. The available Data Studio workflow is documented, but fresh object allocation and exact ID discovery in this account are not performed or established. Do not guess IDs or add an HTTP bootstrap path to work around that blocker.

Run the offline generator with Node 22.18+ only after the operator supplies the actual values in a JSON descriptor, with exact keys hostWorker, authorityId, objectId, limit, leaseMs, createdAt, acknowledgment. It only emits a plan, not a deployment. No CI or tests. No plan invocation during this increment.

## Architecture

```mermaid
flowchart TD
 O[Deployment owner / offline plan] --> S[Admin-only SQLite initialization]
 S --> D[Exclusive pinned admission object]
 H[Private host - all HTTP denied] --> D
 W[Future reviewed serving Worker] -. private binding not installed .-> D
 D --> R[Durable request slots and quarantine]
 R -. independent .-> Q[Supabase canonical quota and dispatch]
```

## Specific cause and solution

The old authority had no deployment composition or explicit initialization procedure. Add a separate private host and offline descriptor generator without changing the existing authority's runtime policy, format or production entrypoint. Never infer a seed from a missing row; no automatic expiry release or restore substitution. Local completion is not independent provider termination evidence. Cloudflare account plan, private host deployment capability, actual object allocation/ID, resource fit, secure restore procedure and owner-selected limits remain unresolved. Auth provisioning blocker from 13D11A remains; do not activate storage.

## Implementation sequence

1. Prepare source entrypoint and offline generator (this increment).
2. Establish actual plan/resource envelope and supported private namespace deployment and ID allocation mechanism. Owner must approve host name, actual limits, and one-time initialization. Do not expose the host to public routes or previews.
3. Provision the isolated SQLite class using the account's supported deployment configuration, establish its exact physical ID, and generate and execute the administrative seed plan only against an approved unused object. Stop on ambiguous outcome.
4. Establish actual machine identities, Auth hook settings, exclusive provider credentials and inventory, destination/global budgets, retained-capacity acknowledgment and restore restrictions. Keep both existing serving and storage gates unchanged until enforceable.
5. Bind the approved object to the final integrated serving Worker; activate only reviewed capabilities, update user manual for actual workflow changes, then finished-product testing and fixes.

References:
- https://developers.cloudflare.com/durable-objects/reference/durable-objects-migrations/
- https://developers.cloudflare.com/durable-objects/observability/data-studio/
- https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/

No Google Drive, CI, builds, tests, live verification, account changes, credential changes, database migration, deployment or user manual change. Source not exercised; not actual provisioning or readiness.
