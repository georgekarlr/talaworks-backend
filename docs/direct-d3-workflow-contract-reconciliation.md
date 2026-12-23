# D3 closed contract reconciliation

## Goals and decisions
Reconcile frontend and backend candidate routes, signed payload inventory, public validators, response limits and capability boundaries without changing the live router, legacy capability envelope, grants or production data. Retain current review branches and existing UI design. Keep independent cleanup fencing as a separately reviewed external dependency.

## Source audit results
- 64 endpoint kinds: 36 metadata, 15 recovery/retirement/cleanup (including 8 job-scoped routes), 13 attachment. Representative path templates are distinct. Metadata and recovery paths agree with frontend adapter definitions; attachment routes follow the same field/reservation/session scope and method conventions. This is static inventory comparison, not a successful network request or runtime route test.
- 77 signed operations in TypeScript, SQL proof allowlist and SQL dispatcher. All 77 exact payload-field lists agree. 76 distinct signed operations appear in route-specific outbound inventories. The legacy private receipt operation has no current route-specific allowance; public receipt lookup uses receiptLookup. Retain it unreachable; do not add a route just to make counts equal. Review whether to remove the legacy signed operation in the later coordinated compatibility review.
- All 10 complete mirrored public contract files examined agree after normalizing browser-safe imports and comments (owner command/admission, applicant, staff, conversation/assignment, owner limits, cancellation, retirement, continuation and operator discovery). Two intentionally reduced browser-safe attachment contracts have matching common scope/reservation/read/page functions; publication receipt validation body matches with a narrower public target type. Server-only provider target and download-target parsing remain backend-only.
- 11 candidate capability keys match and remain false; client review guard remains false. Frontend owner-only approval/renewal methods now also require the owner capability, consistent with their current UI. This is a conservative client boundary, not replacement for SQL actor/role validation. SQL has additional finer-grained enablement gates; no claim that 11 public flags alone express every database prerequisite.
- Add backend route/signed-inventory regression fixtures and frontend hard-off/zero-transport regression fixtures. These new test files were committed, not executed during this stage.

## Specific cause and solution / before and after
The canonical SQL exact-key helper sorted actual object keys but compared them with the expected array as authored. Earlier candidate functions contain unsorted expected arrays (admission configuration, reservation and read scopes, cancellation, multipart request, detach and retirement among others). Rather than maintain repeated copies of functions solely for array order, normalize both arrays using deterministic ordering in a final guarded candidate. Exact key sets remain required; missing, additional, duplicate or null expected keys and non-object inputs are rejected. Reject multidimensional expected arrays before array_position. Keep signature, ownership and grants unchanged; add SQL self-checks. The new candidate requires postgres review context, disabled quota enforcement and all existing workflow enablement flags off under explicit locks. This is an unapplied source candidate, not live migration.
The closed-reservation page client allowed 8192 bytes while the recovery broker budget used the generic 4096-byte default. Align only that page with its existing 8192-byte client bound. Do not enlarge the generic limit. No user-visible layout changes.

## Architecture
```mermaid
flowchart LR
 F[Frontend strict adapters / local hard-off guard] --> R[64 candidate route kinds]
 R --> O[Role-specific outbound allowlists]
 O --> S[77 signed payload contracts]
 S --> D[Signed SQL proof and dispatcher]
 D --> K[Exact-key and canonical scope checks]
 K --> V[Bounded validated response and actor verification]
 V --> F
 C[Independent durable fence authority - absent] -. required for cleanup .-> O
```

## Dependency ordering for this review branch
Earlier foundation/hosted attachment and accounting prerequisites remain grouped in direct-d3-workflow-lifecycle-composition.md. The latest concrete dispatcher/projection tail, in required relative order, is:
1. Existing inspection, terminal removal, signed removal, continuation, evidence continuation, expanded-targets, attachment retirement and unspent-retirement candidates, in their previously documented relative order.
2. Owner admission, extended admission, owner serving, owner discovery, applicant serving, staff serving, conversation/assignment serving. Owner discovery requires owner serving; staff requires applicant; conversation/assignment requires both. Review existing full historical prerequisite DAG before applying any of these.
3. hosted-d3-workflow-recovery-operator-discovery-candidate.sql
4. hosted-d3-workflow-recovery-assigned-inspection-candidate.sql (latest 77-operation proof/dispatcher)
5. hosted-d3-workflow-recovery-recheck-projection-candidate.sql
6. hosted-d3-workflow-recovery-removal-projection-candidate.sql
7. hosted-d3-workflow-contract-reconciliation-candidate.sql (canonical helper and isolated SQL self-check)
This is a relative review order, not an executable migration script. No candidate has been applied here. Validate guard constraints, exact signatures, ACLs, dependency objects, trigger accounting and locks in a disposable database before execution approval.

## Independent distributed writer fencing: preparation, not implementation
The existing verifier pins an independently trusted issuer and validates exact target, actor/session, challenge, durable writer fence, positive prior-write drain and no external writers. The missing issuer cannot be replaced by process-local counters, elapsed time, absence listings or self-issued proof in the cleanup worker. Before activation:
- Define a durable per-target admission/fence authority shared by every writer path, including single and multipart dispatch, and register admitted writes before provider requests.
- Require durable exclusive fencing and positively drained admitted work; a timeout, crash, lost response or unknown provider writer leaves the scope held. No expiry-only unlock or optimistic absence assumption.
- Establish restricted provider credential ownership, prevent uncontrolled external writers, separate authority signing key from cleanup/transfer credentials, and validate deployment-specific trust and recovery procedures. Bind signed challenges to the exact target and operator session through the approval window.
- Require concurrent writer/fence race, uncertain write, process restart, expired/replayed/wrong-target attestation, unauthorized credential, and unavailable authority tests. Independently review release/recovery policy and credential isolation. Do not create a permissive issuer or activate cleanup until those proofs exist.

## Next implementation and verification sequence
1. Run full frontend lint/build/test and backend test suites in isolated checkout; execute new inventory fixtures, then reconcile any failures.
2. Validate historical SQL dependency chain, all exact-key and command receipts, privileges and hard-off guards in disposable database; check accounting and transactional/concurrent behavior.
3. Exercise browser owner/applicant/staff/attachment/operator scenarios against isolated fake transport only. Verify unavailable flags, stale role/session, cancellation, recheck, uncertain outcomes and no unintended retry or data exposure.
4. Implement and independently review the actual distributed fence issuer/admission boundary and provider credential isolation before any cleanup enablement. Preserve disabled flags until explicit coordinated review.
5. Update user manual only for approved, actually accessible behavior; no current user-facing behavior changed.

## Limits
Static source comparisons and commits only for this stage. New regression tests and SQL self-check not run; no full compilation, CI, database execution, migration, real provider operations, activation, merge or deployment. No claim of full SQL DAG closure, runtime correctness or production readiness. Existing earlier parser-only test report is distinct from these new unexecuted tests.
