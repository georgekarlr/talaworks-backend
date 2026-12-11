# Closed D3 attachment HTTP and signed operation integration

## Goal and decisions
Compose the existing D3 private reserve, read and receipt routines with fixed signed operations and bounded HTTP candidates. Reuse the existing combined worker admission, request normalization, provider reader and verified download; preserve D2 routes, UI and guide. No runtime registration or activation.

## Before / after
Previously only the single transfer route was composed. Add four operations: reserve, page, downloadTarget, receiptLookup; a private receipt lookup derives attempt/destination from the original authenticated reservation, not browser metadata. The D3 signed inventory now has eleven operations; the D2 inventory is unchanged. The revoked invoker wrapper remains revoked.

## Architecture
```mermaid
flowchart LR
 H[Exact nested workflow routes] --> A[Shared bounded admission]
 A --> S[Operation-specific signed proof]
 S --> R[Private reservation / page / receipt]
 S --> T[Private download target]
 T --> V[Exact-generation verified download]
```

## Specific logic and implementation
1. Extend fixed D3 signer and SQL dispatcher; retain original private authorization and nonce checks. Reserve requires existing ownership/reservation/transfer gates; read operations require existing read gate; receipt uses transfer gate. No new table, grant or gate activation.
2. Reserve is restricted to 5,000,000 bytes while multipart is unavailable and requires room for reservation and publication revision increments. SQL invokes existing reservation function under the shared budget lock. Receipt lookup uses authoritative resolver and exact original session and publication receipt, not a repeat write.
3. Nested field path remains identical to transfer prefix. POST /attachment-reservations accepts only JSON bytes,mime,requestKey,sha256 (max 4096 bytes), three revision headers. GET /attachment-reservations/{reservationId}/receipt uses original post-reservation revision headers. GET /attachments uses access/history, submission revision, page limit 1..50 and optional after headers. GET /attachments/{attachmentId}/download uses access/history and submission revision. No query, filename or provider metadata. All routes exact lowercase UUIDs.
4. Narrow broker allowlist per route: no provider lane for reserve/page/receipt, download permits only authorization, bucket metadata and generation read. Download uses existing B2 transfer key config but exposes reader only; separate read-only credential design remains a future review. Recheck exact target and current user after buffered SHA-256 verification. Existing 8/2/64/120s bounds shared; D3 GET classified read. No raw target returned.
5. Complete D3 cancellation, multipart and recovery, admission, owner configuration, frontend integration and then consolidated tests/fixes.

## UI / limitations
No UI change; no manual change. Proposed 66/53/five schema inventory unchanged. No testing, CI, build, migration, credential changes, grants, live provider requests or deployment. SQL and TS unverified; actual browser fixed-length request support, access header contract, database prerequisites, read-only provider credentials and production serving remain unresolved. The current hard-off guards prevent successful live operations. Receipt lookup is exact replay only, not historical listing. No automatic transfer retries or physical capacity release.
