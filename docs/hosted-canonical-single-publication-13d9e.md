# 13D9E — single transfer and canonical publication

2026-12-10. Predecessor 13D9D b7f95679b781643e3538e9365ef2aa9bb4d6ab8b. Source only. No Google Drive, CI, tests, builds, live verification, SQL execution or deployment.

## Goals and before/after

Before: v2 canonical claim/spend and private provider adapter existed separately. After: unregistered single-transfer composition, fixed purpose-specific machine RPC client, inert SQL record/publication transaction and receipt retention. Reuse existing applicant/staff-output commit semantics, canonical reservation physical charge and private generation readback. No new endpoint on serving Worker, no UI change or manual update. No new infrastructure.

## Logic

1. Pin server-owned actor/session and request scope, copy bounded bytes, call canonical claim and validate exact returned claim, manifest, object, slot, revision and digest. Applicant claim draft now projects slotId for exact receipt validation.
2. Use the existing v2 provider adapter with private fixed RPCs for one-use spend, positive observation and uncertainty. Authenticate transfer machine with pinned provider JWT/JWKS before every RPC; reverify live actor for claim/spend/publication. Positive observation does not need current user session, but requires exact immutable scope and machine. No retry on unknown acknowledgment. SQL records both existing canonical stored marker and v2 positive observation atomically. SQL trusts verified machine-side provider observation, not a signature from B2. Privileged machine ownership and legacy credential isolation remain essential.
3. Read exact generation and verify full SHA-256 and length; publish only with fresh canonical authorization and exact stored claim/receipt. Existing canonical commit function updates attachment or output draft and revision. Same transaction records redacted publication receipt and timestamp. No second mutation or automatic receipt replay after uncertain commit acknowledgment.
4. Published attempts no longer count against extra global/destination admission budget. Their unreleased canonical reservations still count against physical quota. Stored but unpublished, uncertain and outstanding attempts remain held. No release of physical storage or cleanup implemented.
5. Fixed invoker RPC names match candidate client, direct application-role execution revoked, unconditional migration interlock and rollback. No role assignments, grants or live RPC registration. Existing serving boundary unchanged. Prior v2 budget function is replaced by extension; apply drafts only as part of reviewed migration, never individually.
6. Existing approved private bucket/credential and no-filename design retained. Machine and provider transports separate and injected; actual trusted deployment boundary and no transport retry policy remain required. Body copying may increase Worker memory. No production resource proof, independent restore controls, historical cutover, actual machine issuance, canonical read-serving registration or multipart integration yet.

## Architecture

```mermaid
flowchart TD
 R[Canonical claim and quota] --> S[Private single-use spend RPC]
 S --> B[Exact scoped B2 upload]
 B --> O[Atomic canonical and v2 stored markers]
 O --> H[Generation readback and SHA-256]
 H --> C[Canonical commit and publication receipt]
 C --> Q[Extra admission hold released]
 C --> P[Physical reservation remains charged]
 B -->|Unknown| U[Retained unresolved attempt]
```

## Cause and solution

A provider receipt alone cannot publish a file or release capacity. Bind canonical stored marker, full readback and final authorized commit to the v2 attempt; keep the published receipt and only lift the extra admission hold atomically with publication.

## Implementation sequence

1. Compose single-transfer private client and provider adapter (this increment).
2. Add atomic known generation recording and canonical publication with separate admission release (this increment).
3. Integrate multipart canonical work projection, exact provider/part binding and final publication; implement positive recovery and safe cleanup/accounting.
4. Complete role/ACL and cutover review, actual machine issuance, bounded retention/restore and production registration. Preserve existing UI and update manual only for changed functionality.
5. Finished-product testing and bug fixes after implementation.

Untested, inactive draft. No claim of deployed atomicity, successful storage operation, actual provider terminal guarantee or completed product. Historical v2 published receipt retention is not scalable indefinitely; later retention design must preserve immutable identity and evidence. Unknown outcomes have no automatic recovery.
