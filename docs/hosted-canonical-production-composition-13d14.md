# 13D14 — integrated production Worker composition (inactive)

2026-12-10. Predecessor 82c62308a228379bb9494b358ad3c4877927fea9. Source-only, no deployment. Existing production Worker remains unchanged.

## Goals, decisions and before/after

Before: compatibility API-only entrypoint and separate canonical serving candidate, but no integrated entrypoint or server-only binding parser for the actual planned runtime. After: one inactive integrated candidate reuses the existing compatibility base, exact direct API policy and canonical storage runtime. The existing default compatibility entry behavior is preserved; a named internal raw base adapter enables a single policy pass without double-normalizing requests. A source-level activation interlock always returns false, so even a complete-looking configuration cannot register storage routes or publish storage capabilities. No public route for inspection or cleanup, no UI change, no user manual change.

## General and specific logic

Separate server-only binding parser checks current API/public/route review flags, rejects acceptance and probe mode, requires existing base feature hierarchy and transfer machine identity with identical project and publishable key. Reject cleanup/removal bindings except explicit false values. Require exact storage limiter and pinned admission object binding. Review JSON has explicit booleans for existing runtime capability flags; mandatory base, coherent staff/multipart/released options. Managed and BYOS arrays are secret JSON, parsed by the actual existing scoped-key parser; each can be empty but combined manifest requires 1–32 unique destinations. Match the exact sorted destination ID/mode/fingerprint tuples against the independent administrative manifest. Intent key is a server-only 32-byte hex secret, no generated default. A syntactically valid key is not proof of entropy, scope or secure rotation. No credential values are printed or committed. These checks establish configuration consistency only, not actual external authority, current quota, provider inventory or exclusive deployment.

Future binding inventory (names only): TALAWORKS_CANONICAL_STORAGE_REVIEW, TALAWORKS_CANONICAL_MANAGED_DESTINATIONS, TALAWORKS_CANONICAL_BYOS_DESTINATIONS, TALAWORKS_CANONICAL_DESTINATION_MANIFEST, TALAWORKS_CANONICAL_INTENT_KEY, existing transfer machine bindings, TALAWORKS_STORAGE_RATE_LIMITER and the pinned canonical admission binding and IDs. No new binding actually created. The base entrypoint still rejects storage enable flags and the ordinary API policy is preserved. The integrated candidate reuses raw compatibility dispatch only after source authorization and local composition succeed; if absent, compatibility's broad reserved-family denial and storage=false capability guard remain. The candidate dispatch applies existing direct API policy, storage edge, bounded per-request native bridge, durable admission and canonical transport. No fallthrough from failed storage operation to base app. Explicit retained-mode removal route denial; other lifecycle commands remain constrained by existing database gates. A complete future capability/UI contract for unavailable removal and permanent capacity retention is still required before actual activation. Do not advertise unsupported actions.

## Architecture

```mermaid
flowchart TD
 R[Direct API request] --> I[Source activation interlock - false]
 I --> B[Existing API-only compatibility]
 I -. future approved cutover .-> C[Canonical integrated candidate]
 C --> D[Existing direct API policy / raw base]
 C --> E[Exact storage edge and private admission]
 E --> S[Canonical Supabase ledger]
 E --> P[Scoped B2 provider]
 C -. removal denied .-> X[No destructive recovery]
```

## Specific cause and solution

The two serving compositions had no reviewed connection and no exact deployment binding reader. Reuse existing application/route policy and parse exact private configuration in a separate module. Do not use an env flag as proof of actual platform or external readiness. Keep the source-level interlock, storage-disabled fallback and filename privacy. Adapt existing UI rather than invent a new design when actual workflow is available.

## Implementation sequence and stopping point

1. Compose integrated source and exact binding reader with disabled cutover (this increment).
2. Remaining work is actual deployment-owner prerequisites, not more automatic preparation: supported Auth user/hook provisioning, actual private SQLite host/namespace/physical ID/seed, owner-selected real group/destination/budgets, Backblaze inventory and exclusive credentials, resource/restore controls, retained-mode acknowledgment. No fake readiness, secrets in chat, credential creation or new infrastructure without actual authorization and supported management surface.
3. Reconcile outstanding runtime and database contracts and user-facing removal limitations with real operational configuration. Only then explicitly approve and implement cutover of the interlock, grants, feature gates and integrated Worker. Existing deployed entrypoint must remain until then.
4. Frontend capability activation and manual update only for actual changed behavior, then finished-product testing and bug fixes as requested.

No Google Drive, CI, tests, builds, post-implementation verification, migrations, credentials, provider calls, infrastructure creation or deployment. Source not exercised. Not a finished product or live integrated Worker.
