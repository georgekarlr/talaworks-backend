# D3 managed foundation — synthetic authenticated test scope

## Observed failure
[CI run 49012238911](https://github.com/georgekarlr/talaworks-backend/actions/runs/49012238911) tested 3110b431b3982bb89e2d735e888964868e892b9f. Both Node jobs succeeded. The PG17 job ran 43 passing Python tests, the actual generic role experiment and 64-source preflight successfully. The corrected cleanup-worker/download/lifecycle order completed. 28 SQL steps completed; step 29 (submitted attachment page API, line 64) failed on SET LOCAL ROLE authenticated. Scratch shutdown succeeded. Steps 30–64 were not attempted.

## Cause and decision
The non-superuser installer cannot switch to the synthetic non-login authenticated role created by the bootstrap. Two original candidates (steps 29 and 37) intentionally exercise that role to verify disabled API boundaries. Preserve their original assertions; do not run the migrations as superuser or remove their checks. No user-facing/manual change.

## Before and after / logic
Before: the original role test fails before checking the closed API. After: the checkpoint runner brackets only the two fixed path/positions with bootstrap grant/revoke transactions. Guard the scratch PG17 context, empty synthetic Auth data, disabled gates, role attributes and absent initial membership. Grant SET only, without ADMIN or INHERIT, and assert exact grantor/options. Run the original candidate through the non-superuser installer. In finally, revoke and verify absence, including on candidate failure. Any grant, candidate or revoke failure stops execution and the existing lifecycle cleans up. The original 64 SQL inputs, transaction boundaries, generic role experiment, full manifest runner and CI trigger are unchanged. This is test-only permission, not a hosted platform permission recommendation. No credentials, live migration or deployment.

```mermaid
flowchart TD
 A[Fixed path and source validation] --> B[Scratch bootstrap SET-only grant]
 B --> C[Original candidate under installer]
 C --> D[Revoke and verify absence]
 D -->|Both succeeded| E[Next fixed step]
 D -->|Either failed| F[Stop and destroy scratch]
```

## Verification and continuation
13/13 local synthetic checkpoint tests passed, previous 9 plus four new scope and failure cases. Exact tested source and test hashes verified before commit. The actual SQL brackets are not executed yet. Fresh CI should run all 47 Python cases and the full fixed checkpoint. Dispatch on the new branch head, inspect both role-test brackets, and stop on the next real failure. No historical source modification, guard relaxation, new application capability or production access. Full foundation, canonical ledger, registry, quota/concurrency and independent authority/provider verification remain pending. Stage 8 remains partial.
