# 13D21F.7C — CI evidence checkpoint and disposable test preparation

## Goals and decisions
Keep the review branches inactive, collect available CI evidence, and improve the disposable SQL fixture's expiry-test orchestration without changing the SQL candidate, application runtime, frontend, production bindings, or database. Do not treat shell-only or offline checks as PostgreSQL or Worker acceptance.

## Specific cause and before/after
The expiry race previously created a proof with a two-second lifetime before starting the first session. Startup and readiness polling could consume the lifetime before the second session actually reached the lock, causing a fixture failure rather than exercising expiry during contention. The shared disposable race helper now supports an optional seventh preparation callback, called inside its subshell only after the first session is observed ready. Existing callers remain unchanged. The provider fixture prepares its synthetic short-lived input there. The existing release callback still executes only after the second session's actual lock wait is observed. A slow or overloaded runner can still fail the observed-wait requirement; this is not a guarantee of timing stability or SQL correctness.

## Architecture
```mermaid
flowchart TD
 A[Start first disposable transaction] --> B[Observe first transaction ready]
 B --> C[Prepare short-lived synthetic fixture]
 C --> D[Start second disposable transaction]
 D --> E[Observe second lock wait]
 E --> F[Release callback]
 F --> G[Commit first transaction and verify outcome]
```

A separate shell regression uses a fake admin function and local temporary marker files to verify the two hooks' ordering and dynamic-scope assignment. It never runs PostgreSQL or connects to any service. The manual Backend CI provider-admission job now runs this shell regression before the disposable SQL suite. No triggers or deployment actions changed.

## Fresh verification
- Initial pinned heads: frontend ec558c4c5f43451ad69bcdcbaf6fc74716d96b71; backend bf028b1a48d3451a87dce45a063260319a37aea3. Both draft PRs #3. No workflow runs returned for either head under workflow_dispatch, push, or pull_request.
- Fresh backend offline harness: 14/14 tests passed (6 orchestration, 3 inactive release, 5 bundle metadata); zero failed, cancelled, skipped. Node 22.16.0, with the existing reduced imports and synthetic transports; not full backend CI.
- New shell-only test passed using the extracted shared race helper. Bash syntax check passed for that extracted helper and the new test. The helper prefix matched the repository prefix length 3520 and FNV-1a checksum d2dfb814. New shell test local Git blob 47d9ff61a8ee94514b4d00f4500a88fe219d61a0 matched GitHub. The full shared helper and provider script were not executed in PostgreSQL or fully syntax-checked here.
- Source commits: shared helper 0ad97d0882a0a364e7775a6f4db4b832ea13b32e; provider fixture c7a8f57138e7706a04624a128e1443c43602256c; shell test c467ad0c0d2d654022520944aabba344299264e5; workflow bcdac9d02f26add441d74d958b8d07df25751452.

## Remaining blockers and next steps
1. Run Backend CI at the current backend review head, including the actual disposable PostgreSQL sequential and concurrency tests. Run Workers compatibility review and Frontend integration review at their respective current heads.
2. Verify actual workflow results and exact commits; fix failures rather than weakening acceptance criteria.
3. The SQL candidate, real factory smoke tests, actual bundle graph, complete Worker runtime, frontend build and React markup remain unverified. Local Node version below repository minimum; Bun and PostgreSQL server executable unavailable. Connected GitHub tools cannot dispatch workflows.
4. Provider evidence, invoice ownership and capability agreement remain outstanding. Keep all billing routes and checkout inactive. No production release, database or infrastructure change, user-facing feature change, or user manual edit.

This is a source/test improvement, not successful completion of F.7 acceptance.
