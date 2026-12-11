# 13D21F.7A — consolidated inactive source acceptance checkpoint

## Decision and scope
F.7 source review is underway; runtime acceptance is NOT complete. Reviewed frontend ec558c4c5f43451ad69bcdcbaf6fc74716d96b71 (review/integrated-worker-frontend) and backend d6bd0f16f563ed29c00e1f6da9c4137a15bb05d1 (api-first-workers-plan). Both PRs #3 are draft. No live merchant operations, deployment, database change, secrets, grants, or route activation. Existing UI design and user guide retained.

## Before / after and architecture
Before: individual F.3–F.6 review notes describe isolated candidates; there is no consolidated acceptance record and the Workers review only bundles the compatibility entry for runtime testing. After: compare exact pinned frontend/backend source contracts, record remaining evidence gaps, add three source-level regression assertions, and extend the manual Workers review to inspect both production bundle dependency graphs. The canonical bundle generated for graph inspection is review-only and is not published as the runtime-tested compatibility artifact.

```mermaid
flowchart TD
 F[Frontend: inactive DTO and status view] --> C[Source contract comparison]
 B[Backend: unmounted candidate] --> C
 C --> G[Source and bundle exclusion guards]
 G --> T[Offline and manual CI evidence]
 T --> A[Consolidated acceptance: pending]
 A --> N[No activation at this checkpoint]
```

## Source findings
| Check | Finding |
| --- | --- |
| Contract version | Both define 2026-11-30.v1 |
| Invoice status vocabulary | Exact four values match: invoice-issued, checkout-review-required, payment-unconfirmed, fulfilled |
| Status DTO | Both use invoiceId, payableMinor, currency PHP and status; frontend rejects mismatched IDs and extra fields |
| Frontend direct route profile | No billing routes; earlier tests explicitly reject status, checkout, reconcile, webhook and legacy billing paths |
| Frontend effective capability | Successful capability response is projected to paymongoCheckout=false; unavailable response also defaults false |
| Checkout UI | Button disabled; read-only canonical status card unmounted |
| Backend production entrypoints | Neither directly references canonical billing candidate |
| Existing capability contract | Exact existing key set omits checkout; adding a checkout field is rejected by compatibility guard |
| Legacy invoice access | Existing legacy billing snapshot is not available through direct profile; canonical invoice discovery and ownership remain unresolved |
| Worker evidence | Existing runtime-tested artifact is compatibility bundle, not canonical billing candidate; source/bundle exclusion check does not prove runtime acceptance |

New tests/billing-inactive-release.test.ts enters the existing backend unit test glob. It checks the shared version/vocabulary, direct entrypoint references and exact compatibility capability contract. Workers workflow adds esbuild metafiles and denies billing composition modules in either production graph; no new deployment or workflow trigger. This is intentionally an inactive-boundary regression, not an assertion of runtime readiness. No application files or user manual changed this checkpoint.

## Evidence and limits
At initial heads, GitHub returned zero workflow runs for workflow_dispatch, push and pull_request for both repositories. Reran the existing six orchestration tests in /tmp/talaworks-f5c using Node 22.16.0: 6 passed, 0 failed/skipped/cancelled. Verified the eight copied composition, boundary, bindings, release, API config, route, fixture and test blobs against the previous recorded Git hashes. Harness contains exact API_ORIGIN and PAYMENT_WEBHOOK_PATH substitutes and synthetic ports; this is not full-repository CI. Local Bun and PostgreSQL server binaries are unavailable. Cross-repository version/state equality and direct-source boundary checks were independently compared from GitHub file responses. Three new unit tests and added bundle graph checks are committed but not executed here. Previous focused suite counts are historical, not fresh acceptance.

## Acceptance inventory and next sequence
1. Run existing manual Backend CI and Workers compatibility review against current backend review head, and Frontend integration review against current frontend review head. Record exact tested commit IDs and run results; resolve failures. The connected GitHub tool exposes run inspection but not new workflow dispatch.
2. Obtain disposable PostgreSQL sequential/concurrency results, verify isolated settlement idempotence and rollback behavior; no production database execution.
3. Resolve provider event evidence contract and unknown-payment recovery policy using independently reviewed non-live evidence. Resolve physical limiter isolation and key ownership review.
4. Resolve canonical invoice ownership/discovery, actual backend/frontend capability agreement, dependency lock reproducibility, and rendered frontend status tests. Existing direct billing paths stay closed.
5. Review actual canonical runtime composition separately from the existing compatibility runtime. This source checkpoint does not certify deployment or release. Do not infer acceptance from source tests or passing compatibility artifacts.

## UI / manual
Existing Capacity & Billing presentation, independent database footprint, and unavailable checkout remain unchanged. No new user-facing instructions.
