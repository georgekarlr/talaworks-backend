# D3 recovered hosted foundation — source-only review

## Goals and decisions
Recover the missing original closed hosted foundation from repository history instead of inventing substitute authentication or registry objects. Preserve exact SQL blobs, manual-only verification, inactive D3 capability gates, ordinary-user session architecture and existing application UI/manual. No execution of archived production migrations, real identity registration, credentials, hook installation, new infrastructure or live changes.

## Specific cause and before/after
The historical dependency review identified missing hosted machine-role, registry, guard and domain adapter prerequisites for the canonical ledger. The older api-first-workers-plan branch (PR #3) contains the historical sources. Recovered the exact seven SQL blobs from archival commit 061cdae4fd9b6907623b73e5d57b55412edda2fc.

| Archived source | Dependency purpose |
|---|---|
| 13D10A foundation | Six restricted roles, private schema, empty RLS registry |
| 13D10B guard/hook | Disabled private guard and unregistered token hook |
| 13D10C issuer | Inactive issuer/registered-subject eligibility boundary |
| 13D10D session boundary | Existing live-session dependency reconciliation |
| 13D10E operation bindings | Closed private transfer operation bindings |
| 13D10F domain RPCs | Inactive retained domain wrappers and adapters |
| 13D11A subject isolation | Immutable registry subject fence and principal exclusion |

All seven recovered files have exact Git blob identity with the archival commit. The earlier 116-file inventory now has 123 unique entries in ten groups. Source order is proposed and incomplete; the inventory remains executable=false, complete=false. The recovered 13D10A–F group precedes the canonical 13D10G–L group; the recovered 13D11A source follows it and precedes the later registry transition. Actual catalog, role and function prerequisites remain unproven.

## Registry transition: clarified, not replayed
The archival [13D15C registration record](https://github.com/georgekarlr/talaworks-backend/blob/061cdae4fd9b6907623b73e5d57b55412edda2fc/docs/hosted-canonical-machine-registration-13d15c.md) describes an operator-specific historical registration, not a reusable SQL migration. It reports a transition from an empty registry to exactly one disabled transfer entry, after checking closed gates, installed identity-isolation triggers, an eligible dedicated Auth subject, no sessions or application principal/identity, and restricted memberships/hook access. The real subject is intentionally not included in the repository record. The historical acknowledgment is not independently verified current database state. No real subject, account, secret or registration SQL was reconstructed or copied in this increment. 13D16A/B require that disabled tombstone; do not weaken those guards or use the old machine serving architecture.

## General and specific logic
- Extend the runner's source-specific external transaction map from 15 to 22 exact paths/hashes. Historical recovered files begin with SET LOCAL and require an external transaction. Preserve their original contents; changes to a pinned blob reject review before execution. The runner uses --single-transaction only for its exact reviewed external inputs. This remains a narrow classification, not an SQL parser or proof of compatibility.
- Reject the older consolidated 13D9J ledger alternative in this sequential 13D10G–L review, consistent with the historical dependency documentation. Preserve the existing rejection of the older 38-table quota baseline in favor of the D3-aware 55-table candidate. Do not install both forms or relax their preconditions.
- The recovered hosted sources rely on original Supabase/PostgreSQL catalog conditions. 13D10B–F and later canonical files pin role grantors and membership attributes, including the historical postgres membership granted by supabase_admin; they also depend on specific ownership, Auth catalog, disabled legacy logins, legacy ACLs and existing domain schema. The generic local initdb superuser and minimal Auth fixture do not establish those conditions. PostgreSQL 17 was the historical environment described in the archival source documentation. Confirm compatibility and independently review the disposable role/extension bootstrap, rather than spoofing live catalog evidence.
- No existing proof, quota, receipt, checkpoint or recovery storage candidate was activated or modified. No machine hook or public route was mounted, no key or provider credential was read, no app UI change. These historical SQL files are archival source dependencies, not authorized production migration instructions.

## Architecture
```mermaid
flowchart TD
 B[Existing legacy schema] --> H[Hosted role and Auth compatibility - unresolved]
 H --> A[Recovered 13D10A-F closed foundation]
 A --> L[Canonical 13D10G-L]
 L --> S[Recovered 13D11A subject isolation]
 S --> R[13D15C synthetic tombstone fixture - unresolved]
 R --> U[13D16A-C closed user-session proof]
 U --> D[D3 accounting and hosted review candidates]
 D --> V[Disposable verification - pending]
```
This is a dependency sketch, not an approved execution manifest.

## Step-by-step continuation
1. Review exact PostgreSQL 17 and Supabase-compatible platform prerequisites, including role grantor/ownership catalog behavior, the Auth fixture's missing catalog characteristics, pgcrypto extension placement and existing D2 ACL/domain dependencies. Obtain an approved secret-free disposable database environment; do not connect to the production project. Preserve the original archived sources and all closed guards.
2. Design a separately reviewed synthetic-only compatibility fixture for the hosted platform and the historical empty-to-disabled registry transition. It must use no existing account, real identity, password, Auth hook activation, machine token or provider secret. Reproduce the closed state and prove subject exclusion and no session/ordinary-identity overlap using local synthetic records. Keep the fixture distinct from production migrations. If the historical preconditions cannot be faithfully reproduced, stop and report the discrepancy; do not silently fake a guard or relax role membership/ownership invariants.
3. Reconcile the exact order of legacy restricted runtime, recovered foundation, canonical ledger, subject isolation, user-session proof/followups and D3 accounting/serving candidates. Select only the sequential ledger and D3-aware quota alternatives. Produce a separately approved complete version-1 execution manifest only after resolving the outstanding dependencies; the grouped source inventory is not that manifest.
4. Run actual disposable PostgreSQL installation and the rollback-only closed writer probe. Then verify populated synthetic accounting, role restrictions, canonical signatures, concurrency and crash consistency. Full builds and independent authority/provider terminal proof remain separate blockers. No release authorization is supplied by these source checks.

## Actual verification
Recovered seven files from archive commit 061cdae4fd9b6907623b73e5d57b55412edda2fc into the existing review branch; each readback blob equals the original. Inventory readback: 123 unique paths, 22 external transaction pins all matching the runner, executable=false and complete=false. Ran the Python harness suite in the local environment against the verified source copies: 22/22 passing, including two new cases for exact recovered pins/replacement-byte rejection and the excluded consolidated ledger alternative. Python compilation passed. Updated runner and test blobs match the tested copies. Actual PostgreSQL binaries remain unavailable and git checkout still fails DNS. No SQL execution, full manifest closure, hosted role compatibility, actual accounting/concurrency, full TypeScript suite rerun, independent journal or provider proof. Verified all 11 backend capability flags and frontend review guard remain false. No live migration, deployment, merge, new infrastructure or manual change. Stage 8 remains partially complete.
