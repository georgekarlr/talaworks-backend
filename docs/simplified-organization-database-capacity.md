# 13D16 — simplified product and database storage pricing

Owner decision, 2026-12-10: one account, multiple organizations, RLS, storage as an independent quota. Standard Organization subscriptions include 1 decimal GB of database storage. Each additional whole GB is USD 1/month (100 cents). No password-based machine account. Retain existing standard base/member/file pricing and negotiated custom contracts; no change to actual payment state.

## Before / after

Before: database rate and included amount unspecified; estimates and landing page excluded the extension. Dormant storage runtime expected a machine account and shared admission authority.

After: standard organization pricing calculates 1 GB + additional whole GB, $1 per extra GB/month, independent of file storage. Frontend estimates and savings include the separate DB line. Backend composable USD estimates and quota arithmetic use decimal bytes and integer cents. Actual entitlement and usage remain server-provisioned; a price estimate is not a subscription or a payment. Existing Auth, RLS and storage-ledger architecture retained.

## Architecture and rules

```mermaid
flowchart LR
 U[User session] --> A[Cloudflare API]
 A --> O[Organizations and groups / Supabase RLS]
 O --> Q[Organization logical DB quota - future transactional enforcement]
 A --> S[Private B2 file storage / independent file quota]
 P[Confirmed subscription entitlement] --> Q
```

- One organization quota shared by all its groups. Applicant records are charged to the receiving organization; shared Auth user records and shared indexes/physical overhead are platform overhead.
- Count durable organization-owned form/rule versions, submission metadata and values, membership and approval/status history, attachment records and retained ledger records. Actual object bytes belong to independent file quota.
- Define a versioned logical byte measurement for each tenant-owned record (deterministic UTF-8 serialized representation, not database file size). Map all tables to tenant scope, including child rows; no unowned or double-counted records. Reconcile existing records before enabling enforcement. No estimated per-form sizes in authoritative accounting.
- For future authoritative quota implementation: one quota row per organization, initialize only from confirmed entitlement; lock that row during capacity-changing writes; compute actual signed byte delta server-side and update usage atomically. Do not trust client-supplied quantities or charges. Keep zero-growth operations, reads and permitted cleanup available; reserve bounded capacity for essential lifecycle completion before accepting new records. Do not release retained data charges before actual permitted disposal.
- Separate global physical-capacity guard from tenant logical quota; 1.5x overhead is a planning assumption, not a customer fee or a guarantee. Free development project cannot guarantee the commercial allowance. No paid resource activated.
- Keep proof foundation from 13D16A inactive until actual user-scoped wrappers and RLS integration complete. Partition request coordination by authorized storage scope, not caller-supplied organization IDs. No machine login or custom SQLite Auth.

## UI

Adapt existing landing page, organization savings and Capacity & Billing cards. Show 1 GB included, extra whole GB at $1/mo, server-reported used/provisioned capacity separately from prospective capacity. Retain existing style, no filenames. Applicant accounts remain free; custom infrastructure remains negotiated. Checkout and quota activation remain unavailable until server fulfillment and enforcement are ready. Manual updated in frontend with new estimate behavior.

## Implementation sequence

1. Define and implement price estimates and pure capacity arithmetic (this increment).
2. Complete user-scoped storage RPC and RLS integration, eliminating dormant machine authorization dependency.
3. Implement server-owned organization quota ledger, table attribution, atomic byte accounting and physical capacity guard. Integrate with each mutating domain operation including reserved lifecycle growth. Do not activate until authoritative data and entitlement exist.
4. Implement distributed admission, private B2 destination configuration and provider-evidence lifecycle; retain existing authorization and immutable dispatch safeguards.
5. Connect confirmed payment fulfillment to entitlement changes. Keep commercial activation unavailable without sufficient physical capacity and explicit authorization.
6. Deploy the integrated product and then test/fix bugs at agreed finished-product checkpoint.

No tests, CI, build, post-implementation verification, deployment or billing changes in this increment. Pure calculation code is not live quota enforcement.
