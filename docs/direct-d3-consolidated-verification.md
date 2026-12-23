# D3 consolidated verification — partial review record

## Goal and decision
Verify the closed workflow candidates without running a live migration, obtaining provider credentials, connecting to production, enabling any flags or issuing a removal. Retain the separate review branch and independent fencing trust boundary. Full verification remains incomplete; no release authorization.

## Verified in this review
The connected GitHub repository was readable, but an isolated git checkout attempt failed because github.com could not resolve in the local environment. No push or pull-request GitHub Actions run was returned for the previous reconciliation commit 0b935a0. Local Node is 22.16.0, below the declared backend engine minimum 22.18.0. PostgreSQL client/server was not available. Do not interpret isolated results as full configured suite, supported-runtime or database verification.

Executed actual Node type-stripping tests on local source copies whose Git blob hashes were compared against the review branch:
- 8/8 existing recovery projection parser tests.
- 11/11 new quiescence verifier tests using ephemeral Ed25519 keys and synthetic attestations.
- 19/19 backend isolated tests passed; zero failures or skips.
- Frontend isolated verification: 15/15 tests passed (8 projection parser, 7 selection); three pure modules and two test files passed strict TypeScript 5.8.3 checking with local Node typings. This is not the repository-configured frontend TypeScript version or build.
- 34/34 targeted tests total. Prior 64 route / 77 signed-operation / 11 capability source inventory comparison remains a separate static review; the route inventory and zero-transport integration fixtures added in the previous stage have not been executed in the full dependency graph.

The new verifier tests cover positive distinct fresh attestations, false durable fence/drain/no-external-writer claims, wrong signing key, signed wrong issuer/challenge/target/actor/session, unexpected fields, expired/short/future proofs, replay, changed target/fence, actor re-verification, pre-aborted and expired targets, concurrent/excessive local checks and unavailable authority. The tests verify the verifier, not real distributed fencing, provider quiescence or production deletion. The synthetic signer is confined to tests and is not an issuer implementation.

## Specific source corrections
Four recently added SQL candidates (operator discovery, assigned inspection, recheck projection, removal projection) originally guarded installation by three workflow flags only. Align their installation prerequisites with earlier review candidates: require postgres current/session user, disable quota enforcement, require all workflow enablement flags false and take bounded locks on gate and quota tables. Preserve existing per-candidate prerequisites and function bodies; exact source readback confirms bodies unchanged. No candidate SQL was executed. The earlier canonical exact-key reconciliation candidate already contains equivalent restrictions.

The frontend now shares pure recovery selection/dispatch identity functions instead of keeping duplicate private workspace helpers. Existing role/cleanup gates and intended rendering unchanged. No manual update while inaccessible.

## Architecture and verification boundaries
```mermaid
flowchart LR
 A[Typed UI selection] --> B[Strict wire projection]
 B --> C[Closed candidate router]
 C --> D[Signed SQL and scope]
 D --> E[Immutable evidence / reserve accounting]
 F[Independent writer admission and drain authority] -. missing .-> G[Attestation verifier]
 G -. required .-> E
```
Targeted tests exercise A, B and G as isolated modules; the cross-layer arrows and C/D/E database execution are not established by these tests.

## Required continuation in an isolated environment
1. Obtain complete pinned review-branch checkouts with lockfiles, supported Node and declared frontend package manager, and install dependencies without production secrets. Run the existing backend npm test and frontend bun run lint, bun run build, bun run test. Run the newly committed inventory and zero-transport fixtures. Inspect compile/test failures before proceeding; no feature flags changed for these tests.
2. Construct disposable PostgreSQL/Supabase-compatible database with required historical schema, roles and reviewed candidate dependency order. Audit all function ownership, execute privileges, dispatcher signatures, constraints and triggers before applying only approved inactive candidates there. Run exact-key self-check and negative actor/session/role/scope, one-shot and reserve-accounting cases; verify all closed gates and rollback behavior. No production database.
3. Exercise owner, applicant, staff and operator views with isolated fake transport, including state transitions and stale session/scope, wrong operator, expired approval, lost response, reload and no automatic provider replay. Check filenames and private evidence are not exposed. Validate route budgets and actual request/response envelopes; no live provider calls.
4. Design and implement independently trusted durable distributed fencing and positively drained admitted writer records across all transfer paths. Verify no uncontrolled writers or shared cleanup/transfer credentials, crash/restart uncertainty, race ordering, expiry/replay and fail-closed unavailable authority. The present verifier does not create or enforce a fence.
5. Review user manual against actual accessible behavior only after successful verification and explicit coordinated activation review. Keep all 11 D3 candidate flags false and no changes to production routing.

## Release disposition
Partial consolidated verification; stage 8 is not complete. No full repository dependency installation, supported-runtime full test suite, browser build, database execution, migrations, actual provider operations, merge, deployment or activation. Missing real external fencing is an independent production cleanup blocker. User manual unchanged.
