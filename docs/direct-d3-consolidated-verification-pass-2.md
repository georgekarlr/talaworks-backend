# D3 consolidated verification — pass 2

## Goal / decisions
Reconcile the effective SQL definitions in the late recovery/retirement candidate chain, preserving the existing draft-detachment policy and review-only gates. No new feature, route, table, grant, UI design or production operation. Inspect source only; the actual PostgreSQL catalog is not available.

## Specific defects, cause and before/after
1. The expanded-target candidate emitted explicit recheck readiness and states, but the subsequent attachment-retirement candidate replaced the page with an older definition. Its effective response would omit two required browser fields and fail closed for the whole queue. Merge the updated projection into the later definition, preserving exact draft-detached publication eligibility. Validate canonical UUIDs and active exact scope for advisory renewal, retain server command reauthorization.
2. The new candidate page excluded every publication, whereas the later recovery scope and queue intentionally allow only exact immutable draft-detached records. This prevented selecting operators for those already eligible records. Use the same negative existence predicate with exact reservation, attachment and organization identity in all three final functions. Non-detached publications remain excluded; unspent-retired attempts remain excluded from candidate discovery. No new permission for submitted content.
3. Evidence-only settlement now explicitly checks both review gates, current authenticated context, canonical job ID and exact matching terminal plus zero remaining completion reserve after the terminal call. Existing same-operator/session requirement remains. A receipt is not emitted on a mismatched terminal or nonzero reserve. The provider lane is not involved.

## Dependency review (source counts only)
| Candidate | Expected tables before | Tables added | After |
|---|---:|---:|---:|
| Recovery inspection | 69 | 3 | 72 |
| Terminal removal | 72 | 3 | 75 |
| Signed removal | 75 | 0 | 75 |
| Recovery continuation | 75 | 1 | 76 |
| Evidence continuation | 76 | 3 | 79 |
| Expanded targets | 79 | 0 | 79 |
| Attachment retirement | 79 | 1 | 80 |
| Unspent retirement | 80 | 1 | 81 |

Owner admission, extended admission, owner serving/discovery, applicant serving, staff serving, and conversation/assignment serving add no tables in source. They must follow the earlier prerequisite chain; the final candidate projection references both retirement relations. Counts do not establish compatibility with any deployed schema. The earlier foundation-to-multipart and legacy quota dependency order still requires a disposable PostgreSQL audit.

## Architecture and sequence
```mermaid
flowchart LR
 R[Expanded recovery projection] --> D[Later retirement definition]
 D --> Q[Final queue with recheck readiness]
 D --> C[Exact detached-draft eligibility]
 C --> P[Scoped operator candidates]
 Q --> V[Strict browser parser]
 P --> A[Locked command authorization]
 A --> E[Evidence-only settlement with exact terminal check]
```
1. Compare each late candidate's table guard and CREATE TABLE declarations; inspect replacement functions in chronological order.
2. Preserve the latest queue schema in the final overriding candidate; align discovery and locked recovery scope, without widening publication eligibility.
3. Require explicit settlement postcondition; add static regression tests over final definitions and table counts. Run isolated source checks where possible.
4. Next: final frontend/backend request/response and payload validation audit; full database authorization, quota/concurrency, Worker runtime and build validation on a disposable environment with pinned dependencies.

## Actual source-check results
Read 15 late candidate SQL files at commit 4c6686a9c26087a8daf5a78f83f72adb808cb714 through GitHub and executed equivalent static assertions in the available JavaScript environment. All declared table-count checks matched (69 to 81), no expected recheck fields were missing from the effective last page definition, the original-session predicate was present, all three final recovery functions retained the exact detached-publication exception, and the evidence-settlement gate/session/postcondition markers were present. These were source inspections, not PostgreSQL or the committed Node test suite. No runtime pass is claimed.

## Limits
No PostgreSQL execution, RLS/ACL enforcement test, live migration, CI, provider access, cleanup, deletion, capacity release or deployment. All activation guards remain disabled. The source table-count sequence is limited to late D3 and assumes the 69-table prerequisite. Real schema compatibility, exact earlier migration order, original-session availability, candidate query performance, full compiler/build and distributed fencing remain open. User manual and UI unchanged because existing intended behavior and disabled availability are unchanged.
