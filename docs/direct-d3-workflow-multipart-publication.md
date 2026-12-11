# Closed D3 multipart work and publication bridge

## Goals / decisions
Represent unresolved operations explicitly in the private work projection, and reuse one canonical publication table for both kinds without treating a part acknowledgment as final evidence. Keep all review-only insert denials and hard-off gates.

## Before / after and cause
Before: multipart progress had no trusted provider/session/part work projection and finish_pending could not distinguish spent from acknowledged; publication FK required a single-upload observation. After: private discover/work/target/publish routines, exact ordered acknowledged intents and pending sequence, a discriminator with mutually exclusive generated FK keys, and a private final evidence view consumed by completion and read validators. Single dispatch is constrained to single-kind attempts.

## Architecture
```mermaid
flowchart LR
 D[Durable multipart spends] --> W[Private work projection]
 O[Positive acknowledgments] --> W
 W --> U[Unmatched spend: unresolved]
 W --> F[All four acknowledged: exact final target]
 F --> V[Shared full-object readback]
 V --> P[Canonical publication]
 P --> C[Existing completion / attachment read projections]
```

## Specific implementation
1. Require inactive empty multipart/attempt/publication state; find exact prior FK by catalog columns and relation. Replace with single and multipart evidence FKs, fixed final sequence four and attempt kind FK. Preserve immutable insert denials; add single dispatch kind FK. Private final evidence view joins only complete multipart ack chain; existing read and form validation use it. No additional tables: 69 / 56 metered / five reserve tables, one new private view.
2. Work and discover bind exact actor/session and original reservation revisions via existing multipart scope and common lock. Work includes server-only claim, progress, acknowledged part intents, provider ID, final generation, unresolvedSequence and dispatchable. Spent without ack is unresolved even on timeout; no explicit unknown write necessary and no inferred absence, release or automatic retry. Expired/stale reservations still deny work; recovery will be separate.
3. Stored target requires acknowledged sequence four, all four acknowledgments and no unresolved spend. Private publish rechecks exact evidence and atomically increments visit/unit revisions using existing publication record/hold trigger. Existing read and completion chain now accepts either exact final evidence kind. Future signed adapter must prove provider provenance and full SHA-256 readback; SQL compares expected metadata, not content.
4. Add composable strict TS work parser and injected publication preparation using existing exact-generation verifier, repeat target reads, actor/session checks and minimal receipt. No live provider/write transport or signed multipart operation registration yet. Existing 5 MB public reserve/download bounds remain pending alignment.
5. Integrate signed multipart operations, trusted provider adapter and route-specific bounded serving; reconcile caps, recovery and removal, admission, frontend. Consolidated testing after product implementation.

## UI / limitations
No UI or manual change. No filename. No tests, build, CI, DB migration, grants, credentials, live provider calls or deployment. All SQL/TS unverified; prior dependencies, constraint compatibility, trigger ordering, reserve sizing and exact provider evidence remain open. The view is private and uses invoker permissions; no external read privileges. Current gates/insert denials prohibit successful live multipart publication. No operational completion claimed.
