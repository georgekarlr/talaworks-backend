# D3 Phase 44A — retained seal and logical restore rehearsal

## Verified baseline
Phase 43B 4277e64f926061b6345bb6c6e4f5775606d362a2, run 49463142351: 580/580 tests per supported Node matrix and all six PostgreSQL rehearsals, including full historical publication evidence replay.

## Goals and decisions
Exercise actual current and stale logical backups of the private pin database, then verify each restored database against a separately retained recovery commitment. Keep replay offline and execution disabled. Use existing PostgreSQL 16 disposable cluster, no external connections, no migrations or live custody.

## Cause and before / after
A coherent old backup can pass self-consistency replay if its own head is trusted. Phase 44A binds the independently retained witness identity/key, paired final pin, ordered witness digests and ordered full-publication archive digests in a domain-separated SHA-256 seal. Only fully reviewed evidence yields the seal. The expected seal is held outside the database and is never read from the restored backup. Exact bytes matter even for semantically valid repacking.

## Architecture
```mermaid
flowchart LR
 S[(Source pin DB)] --> B[Revision 1 and 2 logical dumps]
 S --> V[Full authenticated replay]
 V --> E[Separately retained seal]
 B --> R[(Fresh restored databases)]
 R --> C[Full replay and seal comparison]
 E --> C
 C --> H[Historical reference only or reject]
```

## Steps
1. Add pure seal derivation and restore review atop the full historical replay. Reject invalid expected seal, mismatch, omissions and repacked evidence. Preserve freshness not-established.
2. Capture actual revision-one backup after first CAS, revision-two backup after second CAS and prior replay. Require local pg_dump 16, private socket and clean environment.
3. Retain verified final seal in a separate fixture file. Restore dumps into two fresh databases, read their actual heads and committed archive rows, and compare. Current restore must pass; old self-consistent restore must fail even though its own historical review succeeds.
4. Test restored history mutation denial. Add four pure regression tests. Verify CI before declaring success.

## UI and manual
Reuse the existing composable architecture. No new UI, user-facing logic, filename display or manual change.

## Limits and next
A hash seal is not a signature or trusted timestamp. Same host/owner and disposable cluster; seal is a separate file, not externally administered or rollback-resistant. Logical restore only, not physical crash recovery, point-in-time recovery or service restoration. A rollback or replacement of the retained seal itself defeats stale detection. No production authority or real provider completeness. Next: independent seal custody, restore process isolation and operational evidence policy. Release remains NO-GO.
