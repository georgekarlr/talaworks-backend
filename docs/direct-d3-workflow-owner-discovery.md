# Closed D3 owner discovery and large publication transport

## Goals and decisions
Complete discovery without prior source IDs, expose full canonical sealed version detail only to the current owner, and carry larger publication definitions within operation-specific bounds. Reuse existing signed proof, admission and canonical SQL validators, no new table, grant, provider operation or activation.

## Cause / before and after
Earlier incoming discovery needed known source group/version, target selection needed IDs, owner detail lacked canonical configuration, and publication was capped at 12 KiB. New cursor pages and exact owner detail address these gaps. Larger publication uses an explicit owner-only limit, not a general storage transport increase.

## Architecture
```mermaid
flowchart LR
 O[Current group owner] --> D[Version detail and cross-group metadata pages]
 O --> P[Bounded large publication]
 P --> S[Operation-specific signed envelope]
 S --> V[Existing canonical SQL validation and seal]
 D --> R[Existing admission and route acceptance]
```

## Specific logic and implementation
1. Same active authenticated owner/group scope and canonical locks. ownerVersionDetail reads exact sealed version and returns definition, guidance, advanced conditions, nullable attachment destination and configured state with current group revision. No applicant data or provider credentials. Historical fixture without canonical publication fails closed.
2. ownerRouteTargets: same organization, different nonarchived groups, sealed versions with first step, existing group grant visibility and owner consistency. Return group/version/title/entry/status/configured only. ownerAllIncomingRoutes: exact owned destination, all sealed nonarchived incoming routes; source group/version/step/route and exact target version/step/acceptance only. Composite cursors handle reused IDs across versions/steps, limit 1..10, deterministic ascending order. No foreign forms/answers or provider information. Target selection deliberately limited to groups visible in existing directory; incoming metadata available to owned destination even without source group grant.
3. Owner publication raw and canonical JSON max 1 MiB, each definition/guidance/conditions still subject to existing SQL 256 KiB component validators. Signed envelope max 1,052,672 bytes for workflow.ownerPublish only, outer encoded RPC body max twice envelope plus 1024. All other envelopes remain 16 KiB. No changes to proof domain, actor/session binding, nonce, expiry or replay controls. Raw vs canonical JSON whitespace/escaping may still cause rejection near cap. Detail response max 1 MiB through explicit operation-specific JSON reader and admission collector. Ordinary JSON reader unchanged. No large request on other routes; no arbitrary endpoint.
4. New signed ownerVersionDetail, ownerRouteTargets, ownerAllIncomingRoutes and three metadata-only POST routes /owner/versions/detail, /owner/routes/targets, /owner/routes/incoming-page under existing inspection prefix. Reuse owner serving dispatcher and sanitized result parsers. Discovery page response max 8 KiB, other existing caps unchanged. Publication still explicit confirmed and idempotency/revision bound. No new tables; proposed 81 tables / 68 metered / 49 signed operations / 36 endpoint candidates.
5. Next: applicant/staff lifecycle serving (start, save/submit, review/accept, request additional, transition, chat and projections), then frontend integration and consolidated tests/fixes. Actual distributed fencing authority remains deployment prerequisite.

## UI and limitations
Existing design and manual unchanged; no original filenames. No tests, CI, builds, migrations, grants, provider requests, activation or deployment. Source only and all gates stay disabled. Real gateway body limits, memory use, SQL canonicalization/compatibility and concurrency remain unverified. Discovery is not a guarantee of acceptance or readiness; existing runtime checks remain. No live publication performed.
