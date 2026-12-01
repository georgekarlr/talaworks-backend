# D2 activation readiness — blocked, 2026-12-02 (Philippine local time)

## Goal and decisions
Complete a reviewable activation path for staff output files without bypassing outstanding safety, reproducibility, or provider requirements. The existing slate UI and applicant/staff workflow stay unchanged; no new UI design, filename exposure, operational permissions, live migrations, service registration or deployment in this checkpoint. D2.19 and D2.20 are internal candidates only.

## Before and after
Before: static privilege assertions and privileged disposable output lifecycle fixtures; real restricted TLS and Node adapter covered applicant functions only. After: the same disposable TLS suite additionally verifies that both service logins cannot directly access private output objects. Positive output execution by restricted roles is intentionally NOT tested or enabled yet.

## Architecture
```
Existing staff UI (not newly exposed)
    -> authenticated case-scoped API (output transfer routes pending)
    -> restricted TLS API login -> pinned manifest -> private output transactions
    -> private generation -> isolated parser + official ClamAV -> commit/release
Independent cleanup worker (not registered)
    -> restricted TLS cleanup login -> exact output target
    -> separately scoped provider removal -> confirmed absence -> quota completion
```
The applicant download path continues to use only released projections. All future public responses must omit filenames, object IDs, generations, storage credentials and physical paths. Existing UI labels, errors and controls must be reused; only update the user manual if a reviewed user-facing behavior changes.

## Evidence and acceptance gates

| Gate | Current evidence | Remaining acceptance |
| --- | --- | --- |
| Database candidate and quota | 49 SQL files (47 baseline + TLS fixture + restricted output denial file), five observed transaction races; 97/97 Node tests | Review migrations for target environment; do not reapply already recorded C2 migrations. |
| Disabled output permissions | Both actual TLS service roles deny 30 private function privileges, four relation/column privileges and ten direct output calls each; no grants added | Explicit review of exact API/cleanup function allowlists; positive scoped tests in a fresh disposable environment, including negative cross-role calls, gate-off behavior and no direct table/column access. Do not grant internal helpers. |
| Runtime dependencies | Applicant Node pg verified using diagnostic pg@8.23.1; 106/106 prior frontend diagnostic tests | Review and lock production pg transitives and restore frontend reproducibility through a separately approved lockfile decision; clean builds and tests on reviewed locks. |
| Scanner | Real distro packages installed, 6/6 structural parser tests passed, failure returns unknown | Runner failure: bubblewrap loopback RTM_NEWADDR Operation not permitted. Validate shipped systemd service under compatible dedicated Linux security policy without disabling host protections, actual isolated parser, official fresh signatures and benign real verdicts. |
| Provider | Stateful local B2 HTTP fixture passed; no live storage or credentials | Independently provision authorized disposable private destination, distinct narrowly scoped transfer and cleanup keys, immutable namespace binding, actual TLS provider calls and exact-generation upload/read/delete/absence checks. No user files, production storage or keys. |
| Staff output API | Dormant repository, scoped reservation and immutable claim/marker/commit contract | After external gates, wire reviewed routes with existing request bounds, verified session, per-principal concurrency, fail-closed validation, safe response and disabled-route regression. |
| Output worker | Dormant output coordinator, exact target and unknown-generation quota retention | After external gates, verify actual restricted output worker, independent credentials, explicit single-target execution, cross-process contention, interruption/recovery and idempotent accounting. No bulk sweep. |
| Release decision | Not ready | Independently verify all evidence on reviewed commit, review configuration, manual and rollback plan, obtain explicit activation approval. |

## Step-by-step order
1. Preserve existing default-off gates and the current regression evidence; keep scanner integration failure visible.
2. Resolve scanner compatibility on a reviewed disposable Linux environment, validate official signature freshness and real end-to-end verdicts. Do not weaken isolation or accept unknown as clean.
3. With separately authorized isolated resources, validate actual B2 provider lifecycle and reconciliation. Avoid destructive actions outside the test namespace.
4. Resolve dependency lock review and frontend reproducibility independently; do not infer approval from a request to continue development.
5. Review minimal role permissions and add candidate positive/negative restricted output execution tests in disposable PostgreSQL only. Validate actor/session changes, quota and release invariants, exact scope, disabled operations and no direct table privileges.
6. Complete D2.19 route and D2.20 worker integration in a disabled candidate, then test the complete workflow in isolated staging, including failure/recovery paths and current access revocation.
7. Review explicit deployment/activation decision, migration history, rollback and user manual. No operational enablement before approval and all required evidence.

## Verified run
[46720488791](https://github.com/georgekarlr/talaworks-backend/actions/runs/46720488791), commit [63c3a8f](https://github.com/georgekarlr/talaworks-backend/commit/63c3a8f6bacf186fe380073761e8c081da336bad): Node 97/97 (zero skipped/failed), Python parser 6/6, SQL/TLS/concurrency and applicant Node adapter success. Actual scanner job failed again at RTM_NEWADDR and returned unknown. Overall workflow not green. No provider calls, positive output service access, live database or operational change. 
