# Closed D3 assigned operator inspection

## Goals and decisions
Continue from owner operator discovery and inspection approval. Provide an explicitly operator-only recovery page and reuse the existing signed positive-only inspection runtime. Keep the owner approval surface, operator inspection and cleanup separate. No provider credentials, object coordinates, filenames, public route mounting, grants, database writes or activation in this source change.

## Specific cause and before/after
The existing recovery job page serves both owners and assigned operators. Its owner branch is broader, making it inappropriate as the sole boundary of an operator workspace. Add a fixed assigned-job page that rejects the current organization owner and reuses the canonical nonowner projection. Also correct the unsorted expected key arrays in the initial inspection open and evidence observation functions. Do not broaden accepted key sets or alter the actual authorization/evidence logic.

## Architecture
```mermaid
flowchart LR
 U[Verified nonowner member] --> P[Assigned operator page]
 P --> L[Stable active membership and owner exclusion]
 L --> Q[Existing canonical assigned-job projection]
 Q --> C[Explicit inspection confirmation]
 C --> O[Existing signed one-shot open]
 O --> I[Read-only provider inspection]
 I --> E[Positive evidence record and status receipt]
 E --> H[Capacity remains held]
```

## General and specific logic
1. Fixed POST /api/v1/workflow-attachment-recovery/operator/jobs/page, inspection surface only. Exact organizationId, after UUID or null, limit 1..10. Existing 1024-byte request and 8192-byte public response limits. Fixed signed operation workflow.recoveryAssignedJobs. Only existing private RPC lane; no provider lane for this page and no inspection-secret load.
2. SQL requires existing hard-off recovery capability, signed user context and canonical inputs. Acquire shared locks on active organization, caller membership and principal; reject current owner. Reuse existing job page, whose nonowner branch requires exact designated operator, original approver still current owner, active group, Owner/Manager role and exact step access. Return only items with job IDs, no awaiting-approval rows or owner renewal permissions. Validate the same subset at worker and browser boundaries. Reuse existing cursor ordering; no new tables. The existing projection omits paused groups; this conservative limitation remains unchanged.
3. Correct expected arrays for workflow_recovery_open_v1 and workflow_recovery_observe_v1, preserving effective expiry, original operation digest, distinct owner/operator, session binding, immutable open, registered provider identity and positive evidence requirements. This candidate follows the recovery operator discovery candidate and the prior continuation/expanded-targets/retirement chain.
4. Existing inspection command uses only job ID and explicit confirmation. The runtime rechecks the actor/session and canonical authorization, obtains bounded read-only provider evidence and returns observed-held only after positive record confirmation. Single put and multipart finish verify the full object's bytes and SHA-256; start verifies session observation, part verifies expected part, not full-object integrity. No missing-evidence assertion, deletion, transfer retry, publication, release, or cleanup.
5. Initial inspection only. A separately authorized recheck requires an explicit server projection of recheck availability and original session binding. Do not infer eligibility from inspection-unconfirmed-held. Recheck approval/execution and removal/settlement remain later work.

## UI and implementation sequence
1. Add private SQL page and exact-key fixes, then extend signed operation, route inventory, serving composition and response limit.
2. Mirror the strict assigned projection in the browser adapter, mount gated operator workspace within existing organization settings for active nonowners, and confirm only current approved-held jobs.
3. Show canonical evidence status without exposing raw evidence or provider identifiers; require refresh after receipt or uncertainty. Use the existing design and shared status labels.
4. Keep all hard-off flags and production forwarding unchanged. No user-visible changes; manual unchanged.

## Verification and limitations
Unapplied source candidate. No tests, builds, CI run, migration, credentials, provider operations, live request, deployment, merge or activation. Validate SQL dependencies and privileges, locks and ownership/role concurrency, response and query bounds, TypeScript and browser behavior in isolated verification. Dedicated truly read-only provider credentials and independent distributed fencing authority remain unresolved. Existing broader recovery job page is retained for owner use; operator-only route cannot substitute for backend execution authorization. Other historical exact-key issues remain outside this targeted change.
