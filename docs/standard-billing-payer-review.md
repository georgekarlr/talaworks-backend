# Private payer and quotation review — continuation
2026-12-13. Disposable candidate only; not a hosted migration, checkout or release authorization.

## Goals and baseline
[CI 49079707611](https://github.com/georgekarlr/talaworks-backend/actions/runs/49079707611) at 37c1c2c25bace68386faddb0464e9446452478ec verified 498 Node tests on each runtime, 72 Python tests, 64/70/75/77 native PG17 checkpoints, including immutable price versions and rollback-only drafts. Preserve those exact SQL sources. Frontend 156 tests previously passed; current public list preview is not actual billing.

## Before / after, causes and solutions
| Before | After |
|---|---|
| Payer reference alone, no current session check | Private canonical actor validation and active payer membership, organization and account lock |
| Quote accepts stored staff quantity with no authoritative derivation | Count distinct eligible active staff across explicit sponsored active/paused groups |
| No persisted group sponsorship | Immutable scoped allocation with unique group and composite tenant references |
| No member identity snapshot | Private sorted group and staff UUID arrays, exact recheck before confirmation |
| Draft references without command | Private server-generated quote from immutable contract rate version, 15-minute expiration, explicit confirmation |
| Unique constraints only | Exact sequential replay and conflict checks, organization-first/account lock and required serializable transaction |

## General and specific logic
```mermaid
flowchart TD
  S[Trusted session claims] --> A[Canonical actor and active payer membership]
  A --> L[Organization and payer account locks]
  L --> G[Explicit sponsored groups]
  G --> U[Distinct eligible active staff]
  U --> Q[Contract rates and nonpayable quote]
  Q --> E[Exact private group and staff evidence]
  E --> C[Confirm only if scope unchanged and unexpired]
  C --> I[Unique nonpayable invoice draft]
  I -. Not connected .-> P[Payment and entitlement]
```
No new application roles, grants or serving endpoints. Private SECURITY INVOKER functions are reachable only by the installer in the isolated review; canonical actor validates session claims against Auth. This is not a trusted production transport: a future adapter must verify credentials and bind claims securely, not accept caller-provided claims. Require serializable transaction and same organization-first lock order used by directory writes. A payer is an explicitly referenced active organization member, independent of case grants; no group rights granted. No allocation consent/reassignment commands yet. Count distinct confirmed, active, unbanned, non-deleted internal principals with explicit Owner/Manager/Processor/Approver/Viewer grants on sponsored groups; exclude nonmembers, revoked, unrelated and unsponsored users. Payer without group grant does not count merely for paying. Active/paused groups supported; archived allocation blocks review rather than silently undercharge. Bound 1000 groups and 10000 staff in this candidate; later assess scalability. Save exact sorted identity sets internally, never expose to client. Same-count membership replacement must fail. Contract version remains immutable, rate values and member quantity derived server-side, GB/TB user quantities bounded. 15-minute nonpayable quote; same exact request replay returns prior ID only if current scope and inputs unchanged, otherwise conflict. Explicit confirmation, scope/expiry recheck, one invoice draft per quote; same confirmation request returns existing ID only while current; different request cannot create another. No payment state or capacity change. Existing immutable constraints and closed ACL checked for seven tables and five routines, including PUBLIC and predefined-role membership. No update of historical SQL.
 
## Specific steps and verification
1. Stage and pin both new sources behind original 77-step commercial checkpoint; preserve the independent 77 run. New 79-step mode with same scratch network isolation, managed-role permission brackets and shutdown.
2. Install private allocation/evidence and routines as non-superuser postgres. Assert RLS, owners, no policies, explicit and effective ACLs. No new runtime role.
3. Rollback-only fixture: synthetic verified Auth/session records; two sponsored groups with repeated staff, revoked and unsponsored members, other tenant. Check exact staff count 2 (payer without group grant excluded), monthly 4500 cents, annual 54000; cross-tenant allocation/account denial, duplicate allocation, exact quote replay, changed request, explicit confirmation, same-count staff substitution, expired quote, exact invoice replay, conflicting invoice request, nonpayer group owner, mismatched session, revoked payer, authenticated denial and no workflow activation. Assert cleanup after rollback.
4. Three additional Python harness tests (expected 75) check preserved prefix, changed source and cumulative budget. Native SQL and all new tests pending CI. The fixture is sequential, not a parallel concurrency proof. Serializable conflict behavior, concurrent quote/confirm/revoke, actual trusted transaction adapter, explicit payer/owner allocation consent lifecycle, negotiated contract terms and durable payment/entitlement remain outstanding. Continue D3 operational testing independently.
5. Later connect only authorized scoped backend projections and frontend confirmation dialogs using existing slate settings design, no raw identities, no payment claims before verified fulfillment. Current frontend and user manual unchanged because no new accessible behavior. No live database, deployment, external provider, merge or capability activation.
