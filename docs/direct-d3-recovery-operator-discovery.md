# Closed D3 recovery operator discovery

## Goals and decisions
Provide an authoritative, owner-only operator picker for an exact recovery attempt and pending operation. Reuse the existing owner metadata serving factory, signed workflow transport and recovery scope function. No provider access, new storage relations, grants, public activation, or original filenames. Use a dedicated review branch.

## Cause and before/after
The existing approval accepts an operator principal ID but there was no authorized projection of eligible operators. An ordinary organization roster is insufficient to establish current group role and step access. The new fixed owner route returns only principal ID and group role for eligible candidates, and approval still rechecks the exact operation and operator. The existing exact-key helper sorts actual keys only: the recovery page, approval and renewal functions supplied unsorted expected arrays. This unapplied candidate corrects those three expected arrays without broadening their accepted key sets.

## Architecture
```mermaid
flowchart LR
 UI[Owner selects recovery attempt] --> R[Owner metadata route]
 R --> S[Signed scoped discovery]
 S --> A[Active owner and pending operation]
 A --> E[Distinct active group owner or manager with exact step access]
 E --> V[Canonical recovery scope check]
 V --> P[Bounded candidate page]
 P --> C[Existing explicit approval and revalidation]
```

## General and specific logic
1. POST /api/v1/workflow-attachment-recovery/owner/recovery-operators/page. Exact request organizationId, attemptId, operationId, after (UUID or null), limit 1..10. Exact response repeats all three scope IDs plus items and nextAfter. Items are strictly increasing principal UUIDs, distinct from the owner; role Owner or Manager only. Cursor must equal last returned ID on a full page. No names, emails, provider metadata or raw evidence in this response.
2. Owner serving route uses existing 1024-byte request and 4096-byte public response bounds, pinned actor, rate limits and fixed signed operation workflow.recoveryOperators. Only existing private RPC lane; provider transport denied. Existing route classifier automatically includes the unique owner path as unavailable. No runtime entrypoint mount.
3. SQL requires both existing disabled owner-serving and recovery flags, signed user context, exact UUIDs, active organization ownership and active membership/principal. Acquire existing global budget lock; pin attempt/reservation, require no existing approval, expired plus grace interval, no active publication or cancellation, exact pending operation. Filter distinct active candidates by canonical role and exact sealed workflow step access; recheck canonical recovery scope for each returned candidate and lookahead row. Any failed recheck denies the page. Query output bounded, underlying roster scan performance remains to be measured. Empty page confers no permission.
4. Existing approval repeats authoritative scope and pending operation validation; discovery is advisory and does not reserve an operator or authorize inspection. No change to approval freeze, physical accounting, provider access, cleanup, or hard-false gates.
5. Correct exact-key ordering for recovery listing, approval and inspection/removal renewal in the same unapplied SQL candidate. Preserve other function bodies and prior signed inventory, add one operation. SQL candidate follows conversation/assignment serving and existing retirement/unspent-retirement dependency chain; reconcile with all later candidate updates before applying.
6. Frontend matches exact contract and reuses organization owner settings. Names may come from an already authorized membership snapshot for display only. Confirmation and refresh required; uncertain action is never auto-retried.

## Verification and limits
Source only, no tests, build, CI, database, migrations, grants, live requests, provider operation, merge or deployment. Review SQL dependencies, privileges/owners, lock order, candidate query scan, role changes and concurrency, proof dispatch inventory, and TypeScript/browser behavior before activation. The distributed fencing authority for cleanup is still missing. Other historical exact-key issues are outside this targeted correction. User-visible manual unchanged because all gates remain closed.
