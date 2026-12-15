# D3 Phase 47A — targeted backend source hardening

## Baseline and goal
Phase 45B exact commit 46dd0c38aeaebded2f55802ed4db62684e390264: 600/600 each Node matrix, six of six PG16 rehearsals. Phase 46 documentation commit 6b5d83c76a30a98711a9398d2b00c1f1e0d7b41c. Harden confirmed ordinary-data and memory-bound inconsistencies without wiring any production route or changing existing signed bytes. This is a targeted source review, not a comprehensive independent security audit.

## Specific causes and before / after
| Concern | Before | After |
|---|---|---|
| Archive packing | Per-field caps, aggregate serialized cap checked after JSON allocation | Raw aggregate UTF-8 budget checked before full serialization, exact final cap retained |
| Array validation | Direct .map/index reads on caller arrays, including getters and overridden methods | Dense ordinary-array snapshot using own enumerable data descriptors |
| Restore sealing | Read evidence after replay to construct seal | Capture immutable evidence once; same captured values for replay and seal |
| Materialized generation | Any positive generation could pass pure reference review with coherent receipt | Enforce consecutive fixture generation at materialized boundary, matching SQL/CLI and archive replay |

## Architecture
```mermaid
flowchart LR
 U[Supplied ordinary evidence] --> B[Bounded descriptor snapshot]
 B --> V[Canonical archive replay]
 B --> S[Exact digest list]
 V --> S
 S --> R[Historical restore seal]
 G[Expected checkpoint revision] --> M[Fixture generation check]
 M --> V
 R --> N[Execution disabled]
```

## Implementation
1. Validate dense own-data arrays, exact shapes, digest and ID fields and bounded UTF-8 materialization. Account raw archive payload bytes incrementally and preserve final serialized-size cap. Do not invoke getters or supplied array methods; proxies remain outside decoded ordinary data contract.
2. Snapshot archive row references with per-row and aggregate limits before replay; reuse immutable row snapshot for seal. No change to valid canonical byte encoding or digest domain.
3. Narrow materialized review to the existing disposable generation protocol (generation equals expected revision plus one). Preserve generic preparation helper; production allocation semantics remain a separate decision.
4. Add five regressions for coherent wrong generation, accessor/sparse/overridden arrays, oversized archive packing and restore evidence reread.
5. Verify CI on exact commit. No production import or route change; diff scope and selected source review only, not whole-repository import-graph proof.

## UI and manual
Reuse existing composable architecture. No user-facing design, filename visibility or behavior change. Manual unchanged.

## Limits and next
The raw budget reduces intermediate allocation but JSON escaping and nested inventory serialization still allocate within bounded input. It is not a general CPU/memory quota or adversarial proxy defense. Full replay complexity, staged archive CAS validation, operational trust, independent review and frontend verification remain open. No release, merge, migration or deployment. Release remains NO-GO.
