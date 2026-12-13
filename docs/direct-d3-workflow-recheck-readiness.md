# Closed D3 recovery recheck readiness correction

## Goals and decisions
Extend the existing signed recoveryJobs page without adding endpoints, provider calls, grants or tables. Distinguish one-use recheck approval, expiry and opened-but-unconfirmed states. Expose only boolean advisory readiness; never expose operator session, assertion, evidence or provider coordinates. Keep all gates off and the existing approval/execution split.

## Before / after and cause
The final expanded-target queue collapsed every opened original inspection into inspection-unconfirmed-held even after a recheck was approved or consumed. The final queue now joins immutable recheck approval/open records and emits recheck-approved-held, recheck-expired-held and recheck-unconfirmed-held, with separate canApproveRecheck and canRecheck flags. Existing observed/removal/settled states retain precedence. A changed session cannot acquire recheck execution readiness.

## Architecture
```mermaid
flowchart LR
 Q[Signed scoped queue] --> I[Original opened inspection]
 I --> A[Owner readiness after expiry and grace]
 A --> C[Explicit one-use approval]
 C --> S[Same operator and original session]
 S --> R[Read-only recheck]
 R --> E[Positive evidence or held]
```

## Specific logic and implementation
1. Modify the final expanded-target candidate projection, not historical deployed migrations. Join existing approval/open ledgers; derive both flags from current owner/operator, exact pending operation ID/digest, active roles, step assignment, active membership, original session for execution, reservation/object identity, cancellation and registered binding checks. Approval requires original open, no prior recheck and effective original expiry +120s; execution requires existing unexpired approval and no recheck open.
2. Keep the page advisory; do not call locking command functions from the queue. Actual approval/open/observe still revalidate under shared budget and row locks and retain unique immutable rows. No retry after a spent/expired recheck. Current session is compared inside SQL only, not returned.
3. Exact response parser requires both boolean fields and rejects contradictory combinations. Correct sorted exact-key arrays for page and affected recheck commands. No new signed operation or route; existing response cap maintained.
4. Add parser regression tests. Coordinate frontend strict contract before any activation; old responses must fail closed. Existing user-facing manual unchanged until activation. Operator candidate discovery remains separate.

## Limitations
Source candidate only; no SQL applied, test suite, CI, build, migrations, grants, provider requests or deployment performed. SQL/TS compatibility and full dependency ordering need consolidated review. Readiness is a momentary advisory projection, not an authorization or proof that an original session remains available to the operator. Existing cleanup fencing remains external. Existing frontend must be updated together before enabling.
