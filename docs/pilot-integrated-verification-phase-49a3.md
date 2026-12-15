# Phase 49A.3 — integrated backend verification

## Goals and decisions
Verify the existing API-first Worker product branch at 061cdae4fd9b6907623b73e5d57b55412edda2fc on a separate review branch. Preserve both existing review lines, default branches, deployment and actual infrastructure. The D3 isolated Node review at 091518134876273795b37495e4bdb88a1187cffb has 605/605 per Node and six disposable PostgreSQL rehearsals; the branches diverged substantially. Do not blanket merge or count those tests as integrated evidence.

## Cause and before / after
The integrated branch CI is manual-only, with no returned exact-head runs and no connected workflow dispatch action. Enable the existing Backend CI and Workers compatibility review workflows on push only for this new review branch. No test cases, assertions, dependency manifests, SQL, feature gates, credentials or application source modified. Existing jobs include Node matrix, provider admission SQL, Worker compatibility/runtime, inactive billing bundle graph and reviewed artifact packaging (no deployment). Their existing runtime isolation and read-only permissions are preserved. Tooling installation remains as previously configured; the temporary Worker tooling transitive lock is not independently pinned by this increment.

## Architecture
```mermaid
flowchart LR
 S[Existing integrated backend source] --> C[Review branch]
 C --> N[Node matrix and disposable billing SQL]
 C --> W[Actual local Worker runtime and bundle checks]
 N --> R[Exact integrated evidence]
 W --> R
 D[Separate verified D3 reference] -. scoped future comparison .-> R
 R --> G[No activation]
```

## Implementation
1. Preserve exact integrated source base and enable branch-only CI triggers.
2. Run existing full configured checks; inspect exact head results and correct confirmed blockers.
3. Compare D3 reference modules against integrated Worker architecture and actual canonical contracts before any compatible transfer; no automatic D3 runtime wiring.
4. Pair with integrated frontend review (same lock, resource hook and browser lifecycle port). Later exercise actual Worker frontend contracts and consolidated authorized live acceptance.
5. Preserve all operational NO-GO gates pending recovery, security and actual provider verification.

## UI and manual
No application behavior, design, filename visibility or user guide change. Existing design retained.

## Limitations
No new live operations, deployment, merge, source hardening or comprehensive security review. CI pending; configured SQL job is scoped to billing provider admission, not every historical disposable database test. No claim that the entire integrated source is verified yet.
