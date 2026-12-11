# 13D21F.7B — offline verification and bundle attribution

## Goals and decisions
Strengthen review-only release exclusion checks without changing the application, frontend routes, deployment, database or capability flags. Retain manual workflow triggers and the existing runtime-tested compatibility artifact. F.7 runtime acceptance remains pending.

## Before / after and specific cause
F.7A checked whether the esbuild input graph was nonempty and excluded billing composition modules. However, two nonempty graphs could be swapped or attributed to an unexpected entrypoint without failing. The inline workflow code also had no isolated regression tests. F.7B extracts the guard into a reusable review script, requires exactly one expected entrypoint in each metadata output, checks input/output attribution, rejects malformed graphs and excluded modules (including Windows path separators), and rejects missing or swapped graph arguments. The expected compatibility and canonical entrypoint order is fixed. The existing workflow invokes this guard after bundling; no production packaging change.

Architecture: manual Workers review -> two review-only metafiles -> entrypoint-aware exclusion guard -> existing compatibility runtime review. The canonical graph remains review-only. Synthetic metadata tests exercise the guard itself, not the actual bundle.

## Current evidence
Initial heads: frontend ec558c4c5f43451ad69bcdcbaf6fc74716d96b71, backend 0f44ea45fcc7952db7c3c7a4cc69dc7d61590d7f. Both PRs #3 draft. GitHub returned no workflow runs at either initial head for workflow_dispatch, push or pull_request.

Fresh local Node 22.16.0 with experimental type stripping:
- 6/6 backend orchestration tests passed (existing reduced-import synthetic-port harness).
- 11/11 frontend contract and presentation tests passed (exact source; no substituted imports).
- 3/3 previously pending F.7A inactive-release tests passed (exact entrypoint sources inspected as text; billing routes use the exact webhook path constant substitute).
- 5/5 new bundle metadata tests passed (synthetic metadata, not actual esbuild).
Total 25 passed, 0 failed, skipped or cancelled. In addition, node --check passed for the review script and two CLI fixture checks verified correct metadata accepted and swapped metadata rejected. No network or external service calls in tests.

Git blob verification: new scripts/check-inactive-billing-bundle.mjs b09c4c2e6b8f55fc2d686d2c10ac79753da015a1 and tests/billing-bundle-exclusion.test.ts 4a002ddada2a59dc1553b454a55a3ff509874abf match repository and local copies. F.7A test a364a81163d34df176bd74cd15f9ebd6aa3fc40e, worker-capability-contract 264cd0596609ae9b2b85e9139987c53bedd6021b, canonical-production-entry 172c6e72a4ac1c7c338d2df2465a4b1932b7f336, compatibility-entry 64c8061eda5a115a9a2530423a4e5553f372cb73 matched as well. Eight orchestration and five frontend files rechecked against recorded F.7A/F.6B blobs. Workflow updated at df1496902ab34608b2a195c7f305b86e201a785e.

## Remaining blockers and next steps
Local Node version is below the backend-supported minimum; local Bun, PostgreSQL server executables and esbuild unavailable. Full CI has not been executed. The GitHub connection exposes workflow inspection but not dispatch. The actual graph guard, complete Worker runtime, database sequential/concurrency checks, full frontend build and React markup checks remain unverified. Earlier provider evidence and invoice ownership/discovery blockers remain unresolved. Do not treat 25 focused tests as acceptance. Next collect actual CI results from the existing manual review workflows at pinned current commits; address failures before any further release consideration. No new user-facing functionality, no manual change.
