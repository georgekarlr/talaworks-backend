# Standard billing foundation — private durable review candidate
2026-12-13. Not release authorization.

## Goal, decisions and baseline
Backend [CI 49075038984](https://github.com/georgekarlr/talaworks-backend/actions/runs/49075038984) passed 498/498 Node tests per runtime, 68 Python harness tests, native PostgreSQL 17 64/70/75 installation steps. Frontend [CI 49073601143](https://github.com/georgekarlr/talaworks/actions/runs/49073601143) passed frozen install, lint/build and 156/156 tests. The pricing API remains a code-backed preview; this new candidate is deliberately independent of live pricing, invoices and entitlements.

Before: the existing database quota candidate and versioned read-only price catalog encode 1 included decimal GB, 100 cents per extra GB, but no durable commercial rows. After: a separately guarded scratch-only private schema establishes immutable standard price versions, organization-scoped payer references, contract snapshots, exact non-payable quote drafts, and invoice draft references. No application role may access this schema. Keep billing tables outside tw_identity so the existing logical quota attribution inventory is not silently changed. Future review must decide whether and how private commercial overhead is attributed. The first price record matches the reviewed list catalog, not a confirmed customer contract. Personal and negotiated custom terms are not persisted by this standard-only candidate.

## Architecture and logic
```mermaid
flowchart TD
 C[Code-backed public list preview] -. Separate source parity .-> P[Private immutable price versions]
 P --> K[Contract snapshot references version]
 M[Organization membership reference] --> A[Private payer account]
 A --> K
 K --> Q[Nonpayable quote draft]
 P --> Q
 Q --> I[Single nonpayable invoice draft]
 I -. Future authorized payment and fulfillment .-> E[Not implemented entitlement]
```
- The database persists USD cents (base 2900, one included member, member rate 100, 1 included GB, GB rate 100, TB rate 1000, 12 annual months). Versions are insert-only; future price versions do not alter existing references. PostgreSQL generates line components and total using bounded integer quantities. Composite foreign keys match rates to immutable version and quote/contract/account organization scope. The draft includes an expiration timestamp, not an executable offer. A unique request ID is scoped to payer account; one invoice draft per quote. No payable state exists. Normal SQL UPDATE/DELETE/TRUNCATE blocked; owner/admin DDL can bypass triggers, so this is not tamper-proof storage.
- Account membership reference is not dynamic payer authorization or active member verification. Quote quantity is not authoritative deduplicated billable membership. No live roles, group funding allocations, custom contracts, renewal periods, tax/FX, payment or entitlement records; no public or privileged application RPC. Future payer authorization must check current principal/session/membership and explicit payer grant independently of case access.
- Enable RLS with no external policies, no external schema/table/function grants; assert closed ACLs and no workflow/registry/budget activation. Keep original historical SQL untouched.
- Synthetic fixture uses the scratch bootstrap identity only for synthetic Auth rows and role-switching, tests DML as the non-superuser installer, then tests authenticated denial. Roll back all fixture changes and check Auth, organization, account, contract, quote, invoice tables remain empty. The single catalog row exists only in the disposable cluster. No persistent customer data.

## Step-by-step verification
1. Stage and hash all original 75 files plus exact two new billing files before connecting to any database. Require self-managed BEGIN/COMMIT for candidate, BEGIN/ROLLBACK for regression by exact pin. Separate new runner uses same unprivileged, networkless private PG17 cluster and original permission brackets.
2. Preserve and rerun separate 64/70/75 baseline modes. New 77-step mode installs scratch schema and runs rollback-only assertions. Four additional Python tests cover source pins, changed candidate, changed fixture and byte budget; expected 72 Python tests. Native new SQL is not yet verified.
3. Check exact source rates, 10 staff + 5 extra GB + 1 TB = 5300 cents monthly and 63600 annual, cross-org membership/account/invoice rejection, price drift, duplicate draft request/invoice, immutable price/draft rows, no payable transition, authenticated denial and rollback. This tests uniqueness constraints sequentially, not concurrency.
4. Next design reviewed persistent migration with actual deployment baseline and lifecycle authorization, explicit active payer and funding allocations, immutable real quote and invoice lines including approved currency/FX/tax, server-side member dedup, concurrency, event ledger and exactly-once fulfillment. Only then connect existing frontend to authorized real billing snapshots. Continue D3 operational tests separately.

## UI and user manual
No frontend or user-facing behavior changes in this increment; retain existing server-sourced preview, settings design and filename privacy. The user manual remains unchanged. No production database connection, billing table migration, provider access, checkout, live charges, capability activation, merge or deployment. Manual CI dispatch required.

## First native run and ACL correction
[CI 49078037693](https://github.com/georgekarlr/talaworks-backend/actions/runs/49078037693) on c2c994f5c22043ae9ab8cf1c6490a6ab4422396c: 498/498 Node tests on each runtime, 72/72 Python tests, 64/70/75 native installation and 77 source pins passed. Step 76 failed the combined final boundary assertion after table, trigger and revoke statements; transaction aborted, cluster stopped, step 77 not executed. The most likely cause is PG17 predefined pg_read_all_data and pg_write_all_data implicit privileges (https://www.postgresql.org/docs/17/predefined-roles.html), not proof of an application grant. Split the assertion into diagnostic row/owner/RLS, unassigned built-in roles, explicit ACLs (including PUBLIC and columns), and effective application access. The two built-ins alone are excluded from the effective checks and must have no members or login/bypass privileges. Explicit ACL checks include those roles. No grants added, no row-level policies, no payment state or activation change. Re-pin exact candidate in same commit; fresh manual CI needed. The specific failing role in the old aggregate assertion was not printed, so diagnosis remains provisional until native execution.
