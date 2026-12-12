# Closed D3 recovery recheck projection

## Goals and decisions
Expose role-specific availability for the existing one-time recovery recheck without inventing a retry, changing the designated operator, disclosing session identifiers or allowing removal. Keep the existing signed owner/operator routes, immutable history, positive-only provider reader and hard-off activation. Adopt the existing UI environment rather than a new design.

## Specific cause and solution / before and after
Previously an opened inspection without positive evidence always appeared as inspection-unconfirmed-held, even after a recheck was approved, expired or opened. Neither owner nor operator could tell whether a separate recheck was authorized. The updated SQL projection returns three recheck states and two strict booleans, based on server time and current authorization. Existing recheck approval and observation expected key arrays were unsorted; sort them while retaining the original exact-key set. The group directory role helper throws for callers without a current grant, including unrelated organization members: discovery queries now filter explicit Owner/Manager group grants with owner-role consistency, active membership/principal and exact step access, and retain canonical recovery scope revalidation for selected roster candidates. Avoid invoking a throwing helper for missing/revoked roster grants.

## Architecture
```mermaid
flowchart LR
 A[Initial open without positive evidence] --> B[Original effective expiry plus grace]
 B --> C[Current owner sees canApproveRecheck]
 C --> D[Explicit one-time immutable approval]
 D --> E[Original operator and exact original session]
 E --> F[canExecuteRecheck and explicit confirmation]
 F --> G[Existing read-only recheck runtime]
 G --> H[Positive observation or unconfirmed held]
```

## General and specific logic
1. Extend the existing inactive recoveryJobs and recoveryAssignedJobs exact response rows by canApproveRecheck and canExecuteRecheck. Preserve existing request and cursor bounds, operation scope and response envelope. No new signed operation or provider lane. Both worker and frontend reject prior shape, missing fields, contradictory flags and unknown states; assigned projection also rejects any owner-only approval/renewal affordance.
2. State order: settled/removal/evidence states retain priority; observed-held takes precedence over recheck-opened, followed by recheck approval expiry, initial opened, and existing initial approval states. Recheck opened without evidence is recheck-unconfirmed-held, unused approved window is recheck-approved-held, expired unused window is recheck-expired-held. No extra renewal or retry of the recheck.
3. Owner approval affordance requires existing unconfirmed opening, effective original approval expiry plus 120-second grace, no recheck already approved, exact pending operation ID/digest, current active owner and operator, Owner/Manager role with consistent group ownership, step access, no cancellation/live publication, canonical object binding/registration and completion hold relation. This is advisory, not a reservation or a guarantee that the original operator session is still active. Existing mutation rechecks canonical scope, actor, operation, grace, and immutable uniqueness.
4. Operator affordance requires a live unused recheck approval, designated current operator, same authorization scope and exact original session comparison against authenticated JWT. Do not expose original session ID/assertion, raw evidence, provider object coordinates or credentials. Execution uses the existing signed recheck-open/observe and read-only provider runtime; no rebind, new operator, or provider mutation.
5. Exact-key fixes for recheck approval and observation, preserve the expanded-target acknowledged-provider identity conflict check. Existing open already requires the exact job ID and session. All flags remain disabled; new SQL candidate must follow assigned inspection candidate and all its prerequisites. No new tables, grants or deployed changes.

## UI and implementation steps
1. Update inactive projection and guarded roster filter, then strict wire parser on both repositories.
2. Reuse owner confirmation dialog for one recheck approval and existing operator dialog for recheck execution. Keep distinct initial/recheck dispatch keys, require current canonical row and explicit confirmation, refresh on receipt or uncertainty. Expired, unconfirmed and wrong-session states remain non-actionable.
3. Add parser regression cases for role flags, state compatibility, wrong-session display, legacy shape, conflicting flags, private session leakage and owner-only records.
4. Review exact SQL dependency order, privileges, query costs, active role changes, original session expiration, command races, response bounds, TypeScript and browser behavior in isolated environment before any activation. No capacity is released.

## Verification and limits
Source only; test files committed but not run. No typecheck, build, CI, SQL execution, migration, provider request, deployment, merge or activation. Original-session recheck can become permanently unavailable after session changes; no fallback is provided. Existing conservative active-group restriction remains. Cleanup removal/settlement authorization and external distributed fencing authority remain separate unresolved work. User manual unchanged as no accessible behavior changed.
