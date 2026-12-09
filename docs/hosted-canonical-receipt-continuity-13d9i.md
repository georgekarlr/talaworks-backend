# 13D9I — interrupted-operation receipt continuity

2026-12-10. Predecessor 13D9H 61026f6822011593c8ac863108935315ffe1e27a. Source-only; no Google Drive, CI, tests, builds, live verification, SQL execution or deployment.

## Goals and decisions

Before: a lost initial multipart or final publication acknowledgment could leave a client without an opaque session or receipt, even if the database committed. After: read-only exact reservation discovery and canonical receipt lookup; existing single and multipart contracts retained. No UI redesign, filename exposure, new endpoint visible to browser, additional infrastructure or activation.

## General and specific logic

- Multipart begin first queries exact authorized reservation under canonical lock and live machine/actor/session/manifest. Existing attempt returns only current progress. The subsequent fresh work query pins all scope; acknowledged start or unresolved spent start returns progress without retransmission. A reserved attempt with no spent operation can request its FIRST durable spend; concurrent attempts contend on SQL uniqueness/sequence. Null lookup only leads to normal one-use claim. No automatic recovery of a race or unknown acknowledgment. No provider ID in UI.
- Single request checks prior publication receipt before claiming, requiring exact original request bytes and SHA-256. An existing unpublished attempt denies rather than reclaims. Multipart commit checks prior receipt before provider readback. Replay only while original actor and session are live, current canonical context allows committed revision, destination binding still exact, reservation unexpired, no pending removal, freeze or release, canonical stored generation/claim/attachment identity agree and stored receipt exactly equals reconstructed redacted projection. Multipart gates apply. No provider I/O, commit, capacity adjustment or historical access on replay. Changed revision/expiry/session requires normal status refresh.
- Lookup and work are not atomic with subsequent requests; each claim/spend/publish still validates independently. Frozen multipart work explicitly denies. Lost publication response with valid receipt recoverable via a repeated original request; absent receipt is not proof no provider action happened. Existing unknown/spent intent never becomes dispatchable from a timeout or an empty listing.
- Two new fixed transfer-only RPCs, private wrappers, application-role revocations and unconditional interlock. No grants, live schema changes or actual production registration.
- Existing API error/status formats and UI design retained. No manual change now because candidate is inactive. If activated, document retry semantics and limitations in manual.
- Limitations: stored but unpublished single uploads, expired or changed-session attempts, interrupted cleanup and independent evidence-backed recovery remain held. No automatic receipt replay after removal; no job takeover or new attempt for unresolved writes. Historical receipt retention and restore controls remain required. Existing multipart status for frozen/expired work is unavailable; use canonical status. Actual deployment admission, legacy cutover and machine/operator/cleanup evidence prerequisites remain unresolved.

## Architecture

```mermaid
flowchart TD
 U[Repeat original request] --> L[Live canonical scope and lookup]
 L -->|Published and still authorized| R[Redacted saved receipt]
 L -->|Multipart attempt exists| P[Current canonical progress]
 P -->|No operation spent| S[First durable start permission]
 P -->|Acknowledged or unresolved| H[Return progress; no repeat mutation]
 L -->|No attempt| C[Normal one-use claim]
 L -->|Inconsistent or frozen| X[Unavailable; retain holds]
```

## Cause and solution

HTTP acknowledgment is separate from durable database commit. Recover only canonical facts, not provider mutations. Do not infer eligibility from a missing response; preserve existing one-use permissions and recheck current authorization.

## Implementation sequence

1. Add exact read-only multipart discovery and receipt SQL candidate (this increment).
2. Connect existing begin and commit/single flows with fixed private RPCs and frozen-work denial (this increment).
3. Consolidate the migration and narrow effective permissions, actual admission and machine/cleanup prerequisites; resolve remaining interrupted single/cleanup outcomes only with defensible evidence. Do not force production activation.
4. Production registration once enforceable, existing UI and manual update only for changed functionality; finished-product testing and fixes after implementation.

Untested inactive source. No proof of database compatibility, production readiness or external termination. No deployment or production changes.
