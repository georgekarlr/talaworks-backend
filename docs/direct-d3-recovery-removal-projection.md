# Closed D3 controlled removal and evidence settlement

## Goals and decisions
Continue from the one-time recovery recheck candidate. Expose separate owner removal approval/unused renewal, assigned operator removal, and same-removal-session settlement from already recorded positive evidence. Retain the existing signed routes, strict command scope, read-only inspection versus cleanup separation, immutable history and hard-off activation. Reuse the existing independently injected quiescence verifier and cleanup adapter, not an invented issuer or local writer counter. This is source-only and does not implement or deploy the external fencing authority.

## Cause / before and after
Previously the existing signed cleanup runtime and evidence settlement command had no authoritative role-specific UI projection; generic observed/approved/evidence states did not authorize a client to act. The page now returns canApproveRemoval, canExecuteRemoval and canSettleRemoval, and restricts removal renewal to a current eligible unused approval while the removal gate is enabled. Existing signed removal, evidence and settlement SQL expected arrays were unsorted; correct the exact sets without broadening the request. Previously the terminal and settlement commands relied on the insert trigger to establish accounting success; explicitly confirm the terminal plus zero remaining completion reserve before returning a positive receipt.

## Architecture
```mermaid
flowchart LR
 A[Positive recovery evidence] --> B[Current owner approval]
 B --> C[Assigned operator request]
 C --> D[Independent durable writer fence]
 D --> E[One-shot exact provider removal]
 E --> F[Positive acknowledgment and exact absence]
 F --> G[Immutable recorded evidence]
 G --> H[Terminal and completion reserve reconciliation]
 G --> I[Same-removal-session settlement if terminal not recorded]
 I --> H
```

## General and specific logic
1. Existing recoveryJobs/recoveryAssignedJobs page response adds three exact booleans. State and scope must agree: observed-held for owner approval, removal-approved-held for operator execution, removal-evidence-held for operator settlement; canRenew for removal-expired-held only when unused, not renewed, and still eligible. Assigned projection rejects owner approval and renewal flags. No new route or provider access on discovery; old wire shape fails closed. Both worker and frontend parse identical strict shapes. Existing limits and cursor remain.
2. SQL metadata gate requires recovery and removal flags. Reuse the existing exact pending operation ID/digest, active owner/operator, current group grants and exact workflow step scope, no current live publication or cancellation, canonical object binding and destination registration. Removal additionally requires positive recovery evidence and matching generation identity/acknowledged provider; unfinished multipart scope cannot have a finish dispatch. Exclude existing terminal. Approval is owner-only, requires no prior removal approval. Execution requires original designated operator, exact matching approval and live unused window. Settlement requires matching recorded evidence and spend, original removal session, no terminal. These booleans are advisory only and do not attest fencing or guarantee operation success. A terminal with nonzero completion reserve remains unresolved, not eligible for repeat mutation.
3. Reuse existing signed cleanup serving factory and runtime. Runtime obtains independently signed durable exclusive writer fence and positive drain/no external writers attestation before spend, repeats verification at required boundaries, uses distinct cleanup credentials, and requires positive exact-target provider acknowledgment plus exact absence. No already-absent inference, retry, arbitrary provider ID, raw evidence or credentials accepted from client. External issuer and distributed write-admission/drain implementation remain absent. Never activate without them.
4. Settlement does not contact the provider. Existing immutable evidence binds exact removal spend, operator/session and target; canonical scope and terminal function revalidate. Correct exact-key ordering for signed removal approval/spend/terminal, evidence and settle commands. Confirm terminal record plus zero completion reserve before positive return. Existing trigger clears only the unused completion reserve, not used database bytes; do not infer a numerical physical or billing release from the UI.
5. Candidate follows recheck projection and its prerequisites. No grants, tables, production forwarding, runtime entrypoint, secret loading or gate change. Existing cleanup flags remain hard false and SQL remains unapplied.

## UI and implementation sequence
1. Add closed SQL projection and targeted settlement/command checks.
2. Update mirrored strict wire parsers and regression fixtures; reject role/state mismatches and private evidence.
3. Reuse existing owner confirmation and assigned operator confirmation UI, gate cleanup separately, warn about permanent removal, keep distinct per-phase dispatch identity and uncertain-result refresh.
4. Run targeted parser regression tests on local exact GitHub-blob-verified source copies. Backend Node 22.16 type stripping: 8/8 passed; frontend isolated TypeScript transpile to CommonJS then Node test: 8/8 passed. These are parser tests, not full repository suites/typecheck/CI, SQL, browser or provider verification.
5. Consolidate candidate dependency order, route inventories, exact response contracts, SQL permissions, concurrency and provider/runtime composition. Independently design and review distributed fencing authority and credential isolation. Do not substitute a mock authority for production.

## Limits
No SQL execution, migration, full typecheck/build/CI, actual browser integration, provider operation, merge, deployment or activation. Existing active-group restriction and original-session constraints remain. Local dispatch locks are not durable across reload/navigation; database immutable records remain authoritative. No user manual update because no accessible behavior changed.
