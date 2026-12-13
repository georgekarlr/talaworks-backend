# Closed D3 isolated recovery and cleanup serving

## Goals and decisions
Provide distinct unmounted inspection and cleanup worker serving factories, reuse the canonical local admission implementation in exclusive operator modes, and keep ordinary D2/D3 admission and provider lanes unchanged. Use explicit trusted opt-in, default false. Cleanup secrets are injected only to the cleanup execution handler; approval routes use only proof secrets. No production configuration or route registration.

## Cause / before and after
Private inspection and removal runtimes had no HTTP serving boundary. Four fixed operator commands now have exact paths, methods, body shapes, minimal responses and separate outbound inventories. Ordinary admission rejects operator routes, inspection rejects cleanup routes and vice versa; separate factories have separate local counters. PostgreSQL remains the distributed authority.

## Architecture
```mermaid
flowchart LR
 O[Owner/operator request] --> I[Inspection serving]
 O --> C[Cleanup serving]
 I --> A[Exclusive local admission]
 C --> B[Exclusive local admission]
 A --> R[Signed approval/open/observe]
 B --> S[Signed approval/target/spend/terminal]
 A --> P[Read-only provider lane]
 B --> Q[Exact deletion lane]
 Q --> T[Trusted quiescence prerequisite]
```

## General and specific logic
- All routes POST under /api/v1/workflow-attachment-recovery: /approve (inspection; exact attemptId,operationId,operatorId,confirm true), /jobs/{jobId}/inspect (inspection; confirm true), /jobs/{jobId}/removal-approve (cleanup; confirm true), /jobs/{jobId}/remove (cleanup; confirm true). Canonical lowercase UUID job; no query, raw target, provider ID, evidence, digest or assertion in request. JSON <=1024 bytes, optional length under parsed edge framing, reject explicit transfer/content encoding and expect. Exact JSON shapes, bounded normalization after authenticated admission. Responses jobId/status or status only, <=4096 bytes, no filename.
- Separate trusted inspection/cleanup configuration, fixed HTTPS origins, CORS, bearer verification, rate check and principal pin. Each instance reuses existing 8 in-flight / 2 heavy / one principal / 64 sequential outbound / 120s deadline bounds. Initial rate and auth deadline 10s. Separate modes cannot be combined with ordinary workflow admission. Admission counters are local and not cross-worker distributed limits.
- Fixed signed RPC lane per route: approve only recoveryApprove; inspect only recoveryOpen/Observe; removal approval only removalApprove; removal execute only removalTarget/Spend/Terminal. Both approval routes deny provider access and do not resolve provider credentials. Existing signer/nonce and SQL hard-off gates unchanged. Read-only inspection outer provider inventory includes authorization, bucket/list/part/info and exact-generation download (10 MiB); cleanup only authorization, bucket/list and one inner exact delete. All metadata bounded 64 KiB; outer lane only validates allowed endpoints, existing inner adapter binds exact target and one mutation. No upload/cancel/general proxy. Existing inspection adapter expects scoped transfer-capable key, but inspection transport denies writes; dedicated truly read-only provider key support remains pending.
- Cleanup requires injected trusted quiescence check, bounded by request signal. No built-in assumption that expiry/freeze proves quiescence. No actual trusted authority supplied. No retry after uncertain removal, no capacity release without terminal proof. Approval and operator role checks remain private SQL.
- No new tables/operations: 75 proposed tables / 62 metered / five reserves / 27 signed operations. Twelve ordinary D3 route candidates plus four isolated operator route candidates. Existing D2/D3 combined factory untouched, no capability advertisement.

## Implementation sequence
1. Add fixed route and outbound inventory module.
2. Extend shared broker with mutually exclusive operator surface mode and minimal response bound; leave default behavior unchanged.
3. Compose distinct operator serving factories and metadata-only approval handlers; load cleanup secrets only for explicit remove.
4. Implement trusted deployment quiescence and credential separation, expired/uncertain job continuation, unfinished-session and committed-attachment lifecycle. Add bounded authorized recovery job discovery before frontend use.
5. Complete workflow admission/owner configuration and frontend, then consolidated tests and corrections.

## UI / limitations
Existing UI and manual unchanged; no filenames. No tests, CI, builds, database access, migrations, grants, credential changes, provider calls, file deletion, new branches or deployment. Source only; no mounts and disabled review gates. SQL and TypeScript compatibility, real browser framing, deployment separation, job discovery, truly read-only inspection credentials, actual quiescence and provider behavior remain unverified. No end-to-end recovery or removal claimed.

## Pass 6 operational review
The current inspection implementation already requires actual read-only provider capabilities; it no longer uses a transfer-capable key. Multipart cleanup is separately scoped because cancellation requires writeFiles at provider authorization; its inner transport still permits only the exact cancellation command, not an upload. A signed quiescence verifier and bounded private-service client exist, but no independently deployed authority or evidence of global writer drainage exists. The verifier now bounds injected authority and actor waits even when a callback ignores cancellation. Production route registration remains absent.
