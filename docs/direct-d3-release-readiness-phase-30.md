# D3 release readiness — phase 30: verification checkpoint and admission identity correction

## Goal and decisions
Continue from a64d8452439a76a10fd708a91ed997537f4536d4. No workflow_dispatch runs were returned for that exact revision. The connected GitHub actions available here have no initial workflow dispatch operation. Local direct Git checkout fails DNS; local Node v22.16.0 is below project minimum 22.18.0; PostgreSQL tools are absent, UID is 0 and unshare --net fails with Operation not permitted. Do not expand canonical publication persistence until actual joined and database integration results exist.

## Specific cause and solution
Phase 25 narrowed the committed-terminal reverse FK to paired commits. However, that alone does not prevent a namespace-only barrier from consuming a pending attempt's UUID, since commits.required_attempt_id is NULL for barriers. An unresolved attempt could then be permanently unable to use its own UUID for the paired commit. Conversely, submission could use an existing barrier UUID. This is a source-level defect, not an observed PostgreSQL failure.

| Concern | Before | Correction |
|---|---|---|
| Barrier inserted after submission | UUID could collide | Before-insert check under shared fixture budget lock |
| Submission inserted after barrier | UUID could collide | Reverse before-insert check under same lock |
| Committed paired attempt alias | Valid own UUID | Existing deferred paired-only FK unchanged |
| Missing database run | Unverified | Remains unverified; manual CI required |

## Architecture
```mermaid
flowchart LR
 A[Attempt insertion] --> L[Existing budget row lock]
 B[Barrier insertion] --> L
 L --> C[Cross-table UUID check]
 C -->|Collision| D[Reject 23505]
 C -->|No collision| E[Existing synthetic constraints]
 E --> F[Review-only fixture]
```

## General and specific logic
- Add one fixture-only trigger function to the Phase 14 extension, installed before INSERT on attempts and commits. Attempt insertion checks any barrier with the same UUID; barrier insertion checks any attempt with the same UUID. Both checks acquire the existing shared budget row lock, already used by the fixture mutation functions. No restriction on legitimate paired commit/own attempt aliasing; the exact deferred paired FK stays intact. The intended concurrency behavior relies on existing read-committed runner protocol and must be tested on real PostgreSQL. This is not complete global identity allocation or a production ACL.
- Replace the old barrier-plus-terminal negative case, which would now fail before the terminal insert, with explicit barrier collision and reverse-order submission collision cases. Reverse test stages a barrier in namespace B and attempts the same UUID in namespace A inside one transaction; expect 23505 and rollback of barrier, attempted submission and meters. Existing missing-paired-commit terminal regression remains. Expected final meter counts remain A8 and B5. No SQL compilation, race or rollback result claimed. Phase 16 inherits the Phase 14 extension.
- Existing Phase 29 manual-only Backend CI and optional d3_persistence input unchanged. No new application or SQL persistence layer.

## Executed verification
Local exact Phase 28 regression rerun: 8/8 passed, strict standalone TypeScript 5.8.3 no-emit passed (admission source 2ee05c4bac3b27f887d1ad13cc4a68ae951e3a91, publication source 782c45e88e2f263f5ec080e6362afc2484623543, publication tests d06041b6dbe8fcd7c2642b812b03e7239554b224). Earlier 84 isolated cases and joined integration not rerun. New SQL and amended runner source-reviewed only. All eleven backend guards remain false. No actual workflow, database or provider operation.

## Step-by-step next action
1. Manually dispatch Backend CI on stage-1 with d3_persistence enabled. Run both supported Node matrix jobs and all six synthetic PG16 suites.
2. Review actual run logs and fix real compile, test, transaction and rollback defects. Verify both insertion directions and concurrent barrier/submission behavior; no release inference from source checks.
3. Once verified, reconcile the full joined contract and canonical signed record with durable publication, independent trust and recovery. Until then, hold additional operational persistence work.
4. No production activation without independent end-to-end verification and explicit approval.

## UI and manual
No application UI changes or filename exposure; user manual unchanged. No live migration, deployment, credentials or provider requests. Release NO-GO.
