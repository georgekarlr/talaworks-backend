# Phase 49D.13 — staff-output canonical publication rehearsal

## Baseline and goal
Backend 8b829f4e58d225b0a98d35f902dfb5038a8317dc, [CI 49555496026](https://github.com/georgekarlr/talaworks-backend/actions/runs/49555496026) all four jobs successful, including recovery observation and completed-job replay denial. Extend the existing canonical multipart suite to staff output, not a second application or provider implementation.

## Cause, decisions and before/after
Prior publication tests covered applicant reservations only. Extend empty fixture dependencies with output columns, enable only local gate values and meter the actual draft/rule/reservation rows. Extract actual output case/draft/context, stored recording, commit, staff service and latest runtime/transfer guards. Exercise the existing canonical publish and receipt functions. Use the existing isolated core applicant submit and owner review, a synthetic already-admitted output reservation and actual canonical spend/observe. A test-only privileged bridge with a NOLOGIN transfer role exercises session/role guard conditions; synthetic runtime/binding preflight is not machine-token verification or production role isolation. Retained-mode admission explicitly denied by fixture. No release to applicant: publication means committed staged staff output only.

| Before | After |
|---|---|
| Applicant-only canonical publication | Staff output branch and exact receipt |
| Minimal output dependency tables | Metered output draft, rules and reservation |
| No staff publication replay test | Case/draft revision, session, bytes, replay and reserve assertions |

```mermaid
flowchart LR
 A[Submitted case in review] --> B[Staff output draft]
 B --> C[Synthetic admitted reservation]
 C --> D[Actual canonical spend and observation]
 D --> E[Actual staff scope and commit]
 E --> F[Redacted staged receipt]
 F --> G[Independent quota and retained capacity check]
```

## Implementation
1. Extend the existing rollback-only fixture and extraction modes; preserve historical sources and support numbered dollar-quote delimiters.
2. Create a real core submitted case and start review; create actual staff output draft. Seed an admitted reservation only, execute canonical multipart operations and actual stored recording.
3. Under the isolated transfer session, deny wrong session, stale draft/case revisions, wrong bytes, wrong receipt draft and duplicate publication. Verify publication after paid-term expiry, exact redacted receipt, original case revision, draft increment, released unused attempt hold and unchanged unrelated recovery/destination charge.
4. Run exact-commit CI; follow with separate single-output/release verification and hosted correction preflight if needed.

## UI and limitations
Existing design and manual unchanged. No visible filenames, prices, backup product, real provider work or deployment. No live data, credential, gate or permission change. Fixture-only privilege, admission and physical binding projections are not proof of hosted authorization, provider provenance, full schema replay, output release or end-to-end online acceptance. CI pending.