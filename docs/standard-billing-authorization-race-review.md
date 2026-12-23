# Connected billing authorization races (disposable review only)
2026-12-13. Baseline: [CI 49103725776](https://github.com/georgekarlr/talaworks-backend/actions/runs/49103725776) at 7d38e3f94f205bfcff35215688b0029a9d89e9f6 passed both 513-test Node jobs and the 83-source connected native PG17 driver checkpoint. The previous native races verified payer-revocation-first and exact duplicate requests. Frontend 164 tests previously passed.
## Goals and decisions
Before: fresh deleted-session denial but no simultaneous deletion fence; only payer-revocation-first ordering. After: a separate 84-source mode adds a temporary Auth-owner row-lock helper in the scratch cluster. The helper locks the verified session/user rows before scoped wrapper commands, rejects missing/expired/deleted/anonymous/banned identities, and requires the existing synthetic bootstrap session, explicit NOLOGIN fixture role and serializable transaction. The synthetic Auth table owner already owns those tables; do not grant Auth table writes to billing installer or application roles. Only installer EXECUTE/USAGE granted on the new private fixture helper. Check ACLs and no membership or Auth write grants. This is NOT a production execution role or migration. Existing 83-source mode remains independent.
```mermaid
flowchart TD
 A[Verified disposable socket and actor] --> B[Restricted wrapper guard]
 B --> C[Temporary Auth-owner session and user row locks]
 C --> D[Canonical actor and payer membership locks]
 D --> E[Existing serializable billing draft engine]
 E --> F[Commit nonpayable draft or reject]
 G[Competing synthetic deletion / revocation] --> C
 G --> D
```
## Specific implementation steps
1. Preserve exact 83-source prefix, pin new setup, cumulative byte budget, two Python tests. Separate fixed driver argument, no arbitrary connection/program/credentials. Old native driver run stays unchanged in behavior.
2. Confirmation-first overlap: hold actual successful invoice SQL before COMMIT, observe idle transaction and competing organization lock wait, commit invoice, allow revocation, then deny fresh revoked replay. Independently assert two historical invoice drafts (one earlier baseline and one confirmation-first), not a new invoice after revocation. Restore synthetic membership only to run independent next race.
3. Deletion-first overlap: delete synthetic Auth session in separate uncommitted transaction, observe competing actual quote wrapper waiting on lock, commit deletion; expect denial or serialization conflict, no additional draft/evidence; fresh quote and discovery denied. Check no workflow activation, exact persisted row counts and connection cleanup. This tests quote creation during deletion, not invoice-confirmation deletion or deletion-first on every Auth mutation.
4. Frontend local lifecycle model separately handles scoped review commands and uncertain acknowledgment without inventing success or automatically retrying. No transport or UI action connected. Existing UI/manual unchanged. No provider, production permissions, payment, entitlement, migration or deployment.
## Verification and blockers
Expected 513 Node tests per runtime (unchanged), 88 Python tests, 84-source native plus connected race checks. Fresh CI required. Still need staff-scope mutation fencing (including inserts), concurrent session deletion during invoice confirmation, final least-privilege runtime role, actual verified credential transport, authorized API lifecycle, D3 operational verification. A scratch Auth-owner helper is not a hosted authorization design.
