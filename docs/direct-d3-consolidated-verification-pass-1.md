# D3 consolidated verification — pass 1

## Goal and decisions
Correct demonstrable integration defects while all D3 capabilities remain disabled. No new feature, UI design, schema table, live data change or deployment. Do not replace the complete PostgreSQL and Worker review with static assertions.

## Verified scope and results
- Frontend main 0f4a39d078e4a5faee429b252eef5b010f85db69: seven exact repository blobs copied into an isolated local directory and checked against Git object hashes. Four recovery contract/policy modules passed TypeScript 5.8.3 strict no-emit check; three existing test files were transpiled with the local compiler and run with Node 22.16.0: seven tests passed, zero failed. This is not the full project compiler or configured runtime.
- Backend stage-1 16a5fd8490a586ff4d6b67c66b233a616b81ed10: statically compared the final SQL signed authorization allowlist, payload-key cases and dispatcher cases with the TypeScript signed operation inventory. All 76 operation names matched in each set with no extras or omissions. Added a repeatable repository regression test for that check, not executed under the full backend runtime.
- Confirmed candidate discovery scope derives reservation group/version/step and uses existing active membership and sealed-step helper. This was source inspection, not a database authorization test.

## Cause / before / after
The original workflow_exact_keys helper sorted incoming object keys but compared against caller-declared expected keys without sorting them. Recovery approvals and several page, conversation and assignment commands supply their expected field lists in semantic order. Valid payloads could fail closed solely because the expected list was not sorted. Canonicalize both arrays while preserving exact membership and cardinality; reject invalid key lists/non-object inputs. Include ten SQL application-time self-checks (not executed locally). The changed source is the inactive publication candidate; existing permissions and feature gates remain unchanged. No claim of successful application.

## Verification flow
```mermaid
flowchart LR
 S[Source snapshots] --> C[Contract inventory comparison]
 S --> T[Isolated TypeScript and parser tests]
 C --> F[Correct shared SQL validator]
 T --> R[Record actual results]
 F --> R
 R --> P[Disposable PostgreSQL and full runtime review pending]
```

## Remaining implementation sequence
1. Obtain full repository checkout, pinned runtime and locked dependencies; run all frontend tests, project typecheck and Vite build, plus backend suite and Worker review in isolated networking.
2. Establish disposable PostgreSQL schema in documented dependency order; verify exact prerequisites, ACL/RLS and hard-off constraints, candidate application, replay/role/tenant/session denial, concurrent state transitions and quota accounting. Never apply to production for testing.
3. Review actual request routing, CORS, browser rendering and session changes. Reconcile remaining defects with regression tests.
4. Resolve distributed fencing authority and provider credential scopes before physical cleanup. Update user manual only once supported user-facing behavior is ready. Activation separate.

## Blockers
Local GitHub clone failed DNS resolution; full dependency checkout unavailable. PostgreSQL executable unavailable. Local Node 22.16.0 is below backend package's >=22.18.0 requirement; frontend configured TypeScript differs from the local compiler. GitHub workflows are manual-only and no workflow dispatch action is available here. Full CI, builds, SQL execution, authorization integration, provider operations, live migration and deployment were not performed.
