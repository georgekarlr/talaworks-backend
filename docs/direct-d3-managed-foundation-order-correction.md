# D3 managed foundation — first observed dependency failure and correction

## Evidence and cause
Manual [CI run 49010728366](https://github.com/georgekarlr/talaworks-backend/actions/runs/49010728366), head 33783fc648e7ddef2446cde8f83d78ee0298f532, completed with both Node jobs successful and the PostgreSQL job failed. PG17 logs show 42 Python harness tests passing, the actual generic role experiment passing, all 64 checkpoint SQL blobs and transaction boundaries verified, then 13 SQL steps completing. At step 14, d2-file-lifecycle-candidate.sql line 10, PostgreSQL reported column "attachment_downloads_enabled" does not exist. The runner stopped without later SQL and successfully shut down the scratch database.

The original legacy runner placed lifecycle before cleanup worker and download. Lifecycle's entry guard requires the download gate and both restricted roles; its final allowlist requires the transfer read-target function and two cleanup RPCs. Cleanup worker creates the restricted cleanup role and its two-function grant boundary. Download requires that role and creates the disabled download gate and the fifth transfer RPC. Thus creating only the missing gate would not satisfy the actual prerequisites. The original three candidate SQL blobs remain unchanged.

## Goals / decision / solution
Correct the three-step ordering in the fixed managed checkpoint, the older disposable SQL regression runner and the non-executable dependency inventory. Preserve exact source hashes, the 64-step checkpoint scope, transaction semantics, role identities, all inactive guards and the original archived SQL. Re-pin the changed checkpoint and inventory provenance. Add an explicit fixed-position guard and negative regression case so the previously failed order is rejected before the database starts, even if a new plan hash is supplied. The legacy runner's separate regression sequence has not been executed in this increment.

| Position | Before | After |
|---|---|---|
| 14 | File lifecycle | Cleanup worker |
| 15 | Cleanup worker | Attachment downloads |
| 16 | Attachment downloads | File lifecycle |

```mermaid
flowchart TD
 A[Attachment cleanup] --> B[Cleanup worker: restricted role and two RPCs]
 B --> C[Downloads: disabled gate and read target]
 C --> D[Lifecycle: seven existing closed gates and exact role allowlists]
 D --> E[Runtime preflight and remaining fixed checkpoint]
```

No new privileges, fake schema columns, disabled guard changes, UI or user manual changes. No production migration, deployment or merge.

## Verification and next steps
The corrected checkpoint preserves the same 64 distinct SQL inputs, their bytes and roles; only positions 14–16 change. Its new blob is 55f4e46cada82db4f2fc9aba1ff5ba0138da2157. The older runner's blob is 3f0a426e4940b03091b2a974576e2a9920a9444f; inventory provenance now records it, with the corrected order and non-executable status. The nine local synthetic checkpoint tests passed, including rejection of the original wrong order even when re-pinned; the runner and tests match the local tested blobs. The previous actual CI evidence is specific to the old commit; no real database has run on this correction yet. Full dependency closure, subsequent 51 steps (including the previously failing step), canonical ledger and registry, accounting and concurrency, provider and independent authority, full builds and release verification remain outstanding.

1. Manually dispatch Backend CI for the new review head (do not re-run the old commit).
2. Inspect the actual checkpoint after source preflight. If a new SQL error occurs, preserve the original guards and investigate the exact dependency or implementation mismatch.
3. Only after the actual checkpoint passes, extend the reviewed sequence toward the canonical ledger and remaining D3 schema. Keep all capabilities disabled and full inventory non-executable.
