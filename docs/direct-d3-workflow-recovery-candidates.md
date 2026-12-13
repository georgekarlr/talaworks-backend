# Closed D3 scoped recovery operator discovery

## Goals and decisions
Use a dedicated signed metadata-only candidate page on the inspection surface, bound to the exact organization, attempt and durable operation. Keep current organization owner distinct from an assigned operator. No provider lane, filename, session ID, evidence or arbitrary group/step selector. No new tables, grants or activation.

## Before / after and cause
The frontend previously used a normal group directory, which might be inaccessible to an organization owner without group membership and did not establish exact sealed-step access. The private candidate projection derives group, version and step from the reservation and returns only eligible active group Owner/Manager IDs and roles, excluding the approver. The actual approval command still locks and revalidates.

## Architecture
```mermaid
flowchart LR
 O[Canonical organization owner] --> Q[Exact attempt and operation]
 Q --> S[Private signed scope validation]
 S --> R[Active membership and group role]
 R --> T[Exact sealed step assignment]
 T --> P[Bounded eligible candidate page]
 P --> A[Separate explicit approval]
```

## Specific logic and steps
1. Add the private projection to the final conversation/assignment SQL candidate, preserving historical schema ordering. Validate canonical owner before lookup, active organization/group, sealed version, expiry plus grace, exact last durable operation, no prior recovery/publication/cancellation, immutable object identity, completion reserve and current registered binding. Filter active principals/members with current Owner/Manager role and step access, exclude actor. Return ten items maximum ordered by UUID. No new mutation or capacity claim.
2. Add one fixed inspection-only POST /candidates/page, signed recoveryCandidates operation and exact parser. Reuse proof signer, existing gate and admission, 1 KiB request and 4 KiB response bounds. No provider credentials or lane. Private function ACL revoked; existing signed dispatcher only.
3. Browser validates scope/role/cursor and matches returned group to queue; names may come from already authorized organization directory, not provider or arbitrary identity data. No need for group directory access; selected candidate must be on current verified page.
4. Regression tests cover scope/role/cursor and surface separation. UI adapts current dialog; manual unchanged while inactive.

## Limitations
Source only; not applied or tested. Readiness is advisory and can become stale; command remains authoritative. No database migrations, CI, builds, live calls, file deletion or deployment. Full SQL dependency/ACL correctness, scan cost, authorization and integration require consolidated verification; no actual distributed fencing authority. All review gates remain off.
