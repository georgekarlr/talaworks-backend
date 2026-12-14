# D3 release readiness — phase 32: first automatic CI defect resolution

## Goals and actual baseline
Backend CI push run 49355195811 for c6a5fd983bc6614fa3bdaa706ddfdf3e3f41935e completed. Both supported Node jobs executed 543 tests, 542 passed and one failed, zero skipped/cancelled; the failing test was the same static recovery dependency table-count check. Previously pending joined chronology, mixed-lane inventory and historical signed checkpoint integration tests passed. PostgreSQL 16 preflight succeeded and four of six disposable suites passed: dual journal, admission attempts, dispatch handoffs, global checkpoint. Writer fencing failed SQL compilation (42601, unparenthesized CASE in PL/pgSQL IF). Credential lifecycle passed absent namespace, rotation versus dispatch and barrier versus dispatch races, then exited 1 with no negative-case diagnostic. No production operation or activation.

## Specific causes and corrections
| Concern | Before | Correction |
|---|---|---|
| Recovery dependency | Regex literal double-escaped, counted zero tables | Correct literal escapes; preserve all count and prerequisite assertions |
| Fencing SQL | IF prior IS DISTINCT FROM CASE parser ambiguity | Parenthesize CASE expression; preserve comparison and denial |
| Credential lifecycle | Rotation helper fixed epoch 1 after barrier; expected 42501 | Assert stale epoch denial 40001; separately supply epoch 2 and assert rotation denied 42501 |
| Negative SQL case diagnostics | Silent grep mismatch | Print expected SQLSTATE and actual synthetic error on mismatch |

Credential failure cause is inferred from source and log ordering: rotate_key accepts epoch 1 then calls append_event with an obsolete epoch, producing stale head 40001 before admission denial. Explicit epoch 2 is denied by rotate_key itself. The original log did not identify the exact failing statement; the next CI run must confirm. No transition or constraint has been weakened. The writer-fencing SQL parse fix is directly grounded in the PostgreSQL error line.

## Architecture
```mermaid
flowchart LR
 A[Automatic CI results] --> B[Targeted source corrections]
 B --> C[Static guard and synthetic fixture tests]
 C --> D[Automatic CI rerun on stage-1]
 D --> E[Review observed results]
 E --> F[Release remains NO-GO]
```

## Verification and next steps
Executed the corrected table-count and prerequisite expressions against all 15 exact candidate SQL sources through the connector runtime; all 15 matched, final count 81. This is a focused source assertion, not a complete Node suite rerun. SQL and shell changes source-reviewed; local PostgreSQL remains unavailable and installed Node below minimum. Commit correction, inspect exact next automatic run and resolve remaining actual failures. Maintain existing automatic CI and isolation. Only after all suites pass consider durable canonical signed publication integration; synthetic database tests still do not establish live authority or provider exclusivity.

Existing application UI and manual unchanged. All eleven guards remain false. No live migration, credentials, provider requests or deployment. Release NO-GO.
