# D3 managed foundation — final probe settings read boundary

## Actual CI evidence and cause
[Manual CI run 49015466962](https://github.com/georgekarlr/talaworks-backend/actions/runs/49015466962) tested cf0c7fb37d7b93aa9ef6c1627d5c986be3d25658. Both Node jobs succeeded. The PG17 job ran 47 passing Python tests, passed the actual generic role-creation experiment and 64-source preflight. Both scoped authenticated tests at steps 29 and 37 completed, including revocation. All 63 installation steps including original 13D10A completed; the final read-only role probe at step 64 failed before evaluating its membership assertions because PostgreSQL restricts current_setting('data_directory') to roles with pg_read_all_settings privileges. The scratch server shut down successfully. The observed 63/64 is checkpoint progress, not a release claim.

## Goals, decision and before/after
Preserve the original probe, historical SQL, 64-step plan, restricted installer identity and role-creation predicates. Before, the final probe could not examine the protected endpoint setting. After, the fixed disposable runner grants inherited read-only settings privileges solely for the final fixed probe and revokes them afterward. Do not make the installer superuser, grant pg_monitor, or remove the endpoint check. This is a temporary synthetic-cluster verification privilege, not a hosted database permission recommendation. No UI or user manual changes.

## General and specific logic
Reuse the closed authenticated-test context guard and absence check to require a private PG17 scratch endpoint, empty Auth users/sessions, disabled gates and no lingering authenticated membership. Additionally require an empty registry and a restricted built-in settings role. Require absence of direct/indirect settings membership and effective access before grant. Grant pg_read_all_settings only to the scratch installer with ADMIN FALSE, INHERIT TRUE, SET FALSE; assert exact direct membership and grantor, effective USAGE and no SET. Keep the original read-only probe under the postgres identity. Revoke using the bootstrap connection and verify no membership, effective use or SET remains. The grant exposes PostgreSQL settings (not just data_directory), so it is restricted to a secret-free, network-isolated disposable environment and only the probe interval. Reuse one composable permission-bracket dispatch for both previously proven authenticated boundaries and the final fixed path/position. In finally, attempt revoke on probe failure; a failed grant, probe, revoke or cluster shutdown cannot report a checkpoint pass. The 64 pinned SQL files and original probe hash are unchanged. No changes to historical owner role memberships.

```mermaid
flowchart TD
 A[63 original installation steps] --> B[Closed scratch state and absent settings membership]
 B --> C[Temporary inherited settings read]
 C --> D[Original read-only probe as installer]
 D --> E[Revoke and verify absence]
 E -->|All checks and cleanup successful| F[Checkpoint pass]
 E -->|Any failure| G[Fail closed and stop scratch cluster]
```

## Verification and implementation sequence
1. Prepared and locally ran all 17 synthetic checkpoint control-flow tests (previous 13 plus four new cases), 17/17 passed; Python compilation passed. The exact runner and test Git blobs are 000d2498bd0f20c57531fcacadcf38774dbae79b and 80d21b807b2ee973e88db29f8764c328a428684d, respectively. Tests verify exact probe scope, grant options, grant failure, probe failure cleanup and revoke failure preventing PASS. These are mock tests, not native SQL verification.
2. Dispatch fresh manual Backend CI at the updated review head; expected 51 Python harness cases. Verify actual step 64 grant/probe/revoke and shutdown. The new settings brackets have not yet executed in PostgreSQL; original role-baseline assertions remain unverified.
3. On a real checkpoint pass, preserve the exact tested evidence and extend toward 13D10B-F and the canonical ledger. The full 123-source inventory is still non-executable. Later Auth ownership/ACL, registry tombstone, quota and concurrency, independent authority and provider integration, frontend/Workers builds and release verification are not complete.

No live database, Auth accounts, provider call, historical SQL edit, automatic CI trigger, merge or deployment. All eleven application capabilities remain disabled. Stage 8 remains partial.
