# 13D8F — production entrypoint activation boundary

2026-12-10. Predecessor 13D8E e1c5913e0ad195544b13515712cd6ab8e65a09d1. Source-only integration, no deployment, CI, testing, builds or live verification.

## Goals and decisions

Preserve the existing compatibility API, existing frontend and canonical authorization. Keep storage and cleanup inactive until actual hosted guarantees exist. No new infrastructure or service binding, no migration, no flag-based bypass, no public recovery endpoint. Do not present this as a completed product or successful production activation.

## Before and after

Before: the serving entrypoint had no storage service and the direct API allowlist denied unregistered routes. Candidate runtime/discovery could be composed separately but was not serving. After: explicit storage-family denial at the existing entrypoint, including legacy unbounded paths, before either configured or unconfigured compatibility handler; successful capability response must satisfy the exact storage-free contract. The unregistered candidate capability projector shares the exact contract validator. No hosted imports or runtime instantiation in the serving entrypoint. Normal health, identity, existing organization/group/data routes and attachment planning keep their established logic. Existing operator health probe is unchanged. A malformed or disabled storage-family path may now receive unavailable rather than an app-specific error; no storage route is enabled.

## General and specific logic

- Keep production serving path API-only. Deny recognized storage routes and reserved storage families, including malformed identifiers, legacy lists and output management, unsupported methods and preflight. Use redacted no-store error, canonical host and CORS checks; do not expose filenames, provider state, private evidence or activation details.
- Capability discovery: exact contract version and exact boolean inventory; all storage keys must be false. Bound successful capability body to 8 KiB with strict UTF-8 JSON; reject inconsistent/oversized/encoded response. Preserve ordinary capability values; no new user-facing keys. Reject rather than silently mask accidental base storage wiring.
- Candidate runtime is still not reachable from the production entrypoint, including if review flags are staged. No automatic selection of a provider, private job authorization or independent evidence issuer.
- Existing UI design and manual stay unchanged because no intended user workflow is enabled or changed.

## Architecture

```mermaid
flowchart TD
 F[Existing Pages client] --> A[Existing Worker entrypoint]
 A --> B[Storage activation deny boundary]
 B -->|Ordinary API| D[Existing direct API policy and application]
 B -->|Storage or legacy storage| X[Unavailable]
 D --> C[Storage-free capability contract]
 C --> F
 H[Unregistered hosted runtime] -. no serving binding .-> B
 H --> E[Independent backing still required]
```

## Production activation decision

**Blocked, not accepted.** Source composition is not equivalent to an independently enforceable production system. The following are hard requirements, not optional enhancements:

| Requirement | Current disposition |
|---|---|
| Independently rollback-protected owner and anchor, exclusive access including older versions and restore controls | Not provisioned or established |
| Actual trusted terminal evidence for every admitted Supabase/B2 call, including unknown effects and delayed completion | Not established; do not infer from HTTP status, timeout, abort, list absence or signatures alone |
| Actual independent canonical outcome issuer and private receipt service | Not provisioned |
| Canonical target/credential authorization and authoritative private operator issuer/live session role checks | Required ports, not established |
| Scalable durable retention and explicit recovery of interrupted owner/journal/scope transitions | Bounded candidate only; no safe takeover |
| Canonical SQL migration prerequisites, narrow grants, issuer hook and separate purpose credentials | Drafts interlocked, not activated |
| Reviewed hosted resource capacity, all-path acceptance and final product behavior | Untested; deferred |

These requirements cannot be removed to force activation. A new paid service or provider was not chosen. If existing approved resources cannot establish independent backing or remote terminal guarantees, keep affected capabilities disabled and require an explicit architecture/scope decision. More local wrappers are not proof of those guarantees.

## Cause and solution

Review flags and a composed candidate are not proof of readiness. Make route denial and capability publication agree at the serving boundary, with no path to the unfinished runtime. Keep unknown-state recovery separate from normal operations. This does not implement missing hosted evidence.

## Implementation sequence

1. Share exact storage-free capability validator (this increment).
2. Add explicit production denial and bounded capability validation at compatibility entrypoint (this increment).
3. Resolve outstanding production prerequisites on the existing approved architecture or obtain an explicit revised scope decision. Do not enable storage merely by toggling flags.
4. Once prerequisites are actually enforceable, implement reviewed serving registration and matching discovery, with no bypass or legacy fallback; retain existing UI and filename privacy. Update user manual only for changed user functionality.
5. Finished-product testing and bug fixes only at requested final checkpoint. No testing or verification performed now.

No deployment or production configuration mutation. Source untested. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
