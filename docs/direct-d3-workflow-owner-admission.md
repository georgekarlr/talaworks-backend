# Inactive workflow owner admission and fencing-service integration

## Goals and decisions
Add fixed bounded transport to an independent authenticated fencing service, not an assertion issuer. Bind exact private target to the challenge for authoritative lookup. Add owner-only readiness and initial paused-group scalar admission selection; advanced conditions, attachment-bearing versions, cross-group routes, existing history and competing legacy intake remain separately reviewed. No group activation or migration.

## Before / after and cause
The quiescence verifier previously accepted an injected request callback with no concrete service adapter. The new dedicated service transport fixes the HTTPS origin/path, request/response bounds and deadline; the verifier still checks pinned Ed25519 signature, challenge, scope and freshness. Owner admission was fixture-only; a closed SQL command now checks paused group, owner, sealed version, revision, eligibility and readiness before inserting initial admission and incrementing group revision. Existing guards remain intact.

## Architecture
```mermaid
flowchart LR
 C[Cleanup verifier] --> S[Dedicated private service transport]
 S --> A[Independent authority: deployment pending]
 A --> C
 O[Group owner] --> R[Readiness projection]
 R --> G[Explicit confirmed initial selection]
 G --> P[Paused group / no activation]
```

## Specific logic / implementation
1. Dedicated service binding receives fixed /internal/v1/workflow-quiescence/attest, no redirect, <=4 KiB challenge and <=8 KiB response, five-second bound. Exact target now included alongside digest; not browser data. Caller must inject authenticated private binding and trusted public key. No issuer, signing key, drain proof or external writer exclusivity is manufactured. Without an authoritative service, cleanup fails closed. Actual authority-side distributed fencing and provider completion remain a deployment blocker.
2. Add hard-false owner admission configuration gate. Under budget and group directory locks, verify current owner, group revision, sealed selected version, paused state, no competing legacy rule/submission, eligibility settings, no prior version switch/history, entry step and lifecycle flags. Block advanced, attachment and cross-group admission pending independent readiness integration. Existing guidance gate respected. Readiness returns bounded blocker codes, configuration requires explicit confirmation. Insert only initial selection, increment group revision and audit; current selection can be read back using refreshed revision. No update/delete/switch or group activation.
3. Two fixed signed operations admissionReadiness and admissionConfigure, isolated metadata-only POST /api/v1/workflow-attachment-recovery/admission/readiness and /admission/configure, exact version/group/revision, confirmation for configure; no provider secrets or transport. Reuse existing owner/operator admission boundary for now. New gate remains constrained false; no grants or route registration. Proposed 81 tables, 68 metered, 41 signed operations and 28 endpoint candidates.
4. Next: advanced/attachment and cross-group admission readiness, owner configuration integration with existing group controls and frontend, dependency review and final consolidated testing. Actual independent authority and custody must be supplied by deployment; no assumption that B2 supplies a provider-side drain guarantee.

## UI and limitations
No UI/manual changes, no filename. No tests, CI, builds, migrations, provider calls, grants, deployment or live configuration. Source only; SQL/TS compatibility, schema dependencies, admission locking and actual service trust remain unverified. Initial scalar selection is deliberately narrower than complete D3 admission. The fencing service transport is not a deployed authority or proof of quiescence.
