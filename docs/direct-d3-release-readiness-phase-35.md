# D3 release readiness — phase 35: canonical vector CLI failure resolution

## Actual baseline
Automatic Backend CI run 49370086470 on 16e429a268f85640bfe9695f5c774bc980c35c96: both Node jobs passed 543/543 tests, zero failed/skipped/cancelled. PostgreSQL job passed five of six runners, including the existing checkpoint baseline races and restart, but the new vector CLI failed during Node parsing with ERR_INVALID_TYPESCRIPT_SYNTAX (return statement is not allowed here, line 46). Consequently the new cross-language integration did not execute. The follow-up mismatch message was a secondary symptom, not evidence of mismatched canonical bytes.

## Goal and specific corrections
Fix the confirmed syntax defect before extending signed full-manifest persistence. Put the complete CLI dispatch into main(args), preserving vector and recovery semantics. Add three normal Node regression cases which invoke the real CLI as a subprocess, compare an independently built exact fixture vector, exercise committed/unknown/wrong evidence replay and reject malformed inputs. Add syntax preflight before starting the disposable checkpoint cluster and explicit failure propagation for SQL/TypeScript vector generation and recovery replay, including within shell command substitutions. Keep exact equality assertions; no test skipped, fixture weakened or signature authority added.

| Concern | Before | After |
|---|---|---|
| CLI entry | Top-level return rejected by Node | Function-scoped dispatch |
| Detection | Only PG16 job invokes CLI | Normal Node matrix directly invokes CLI |
| Failure diagnosis | Failed command reported as byte mismatch | Distinct generator/lookup/replay errors |
| Database safety | Existing disposable PG16 only | Same; parse check before cluster |
| Signed full-manifest extension | Planned | Deferred until actual cross-language pass |

## Architecture
```mermaid
flowchart LR
 N[Normal Node matrix] --> T[Real CLI subprocess tests]
 P[Disposable PG16 runner] --> C[CLI syntax preflight]
 C --> V[SQL and TS vector comparison]
 V --> R[Persistence and recovery replay]
 T --> E[Actual CI review]
 R --> E
 E --> G[Execution disabled]
```

## Verification and next steps
Source patch and candidate blob integrity checked. Local environment has Node 22.16.0 below project minimum and no PostgreSQL. New CLI regressions and amended runner require actual automatic CI execution; do not claim a pass before the logs exist. If green, advance a separate signed full-manifest rehearsal using synthetic in-memory Ed25519 keys and independently pinned predecessor. No production adapter, authority, signer, trusted clock, provider effects or deployment. Existing UI and user manual unchanged, all eleven capability guards false. Release NO-GO.
