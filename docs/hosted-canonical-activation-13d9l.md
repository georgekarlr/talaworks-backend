# 13D9L — activation preparation and concrete go/no-go boundary

2026-12-10. Predecessor 13D9K 9b803c995313921d70e781748eb68fbb32a974f2.

## Goals and decisions

Before: canonical serving accepted an injected authority stub and actor verifier, with a 64-outbound-call cap; v2 database candidate remains interlocked. After: native fixed-object binding reader, exact physical and logical authority pinning, versioned transition envelopes, bounded canonical pre-admission identity calls, tightened provider URL framing and 40-call source ceiling. No activation flag or new default serving entrypoint. The existing API-only entrypoint still refuses storage. Preserve current frontend design, hidden filenames and user manual.

This phase is the end of speculative activation preparation. The next step is a deployment-owner go/no-go decision based on actual prerequisites, not another automatic development phase. Do not remove interlocks, create credentials or provision infrastructure on the strength of this document. No Google Drive, CI, tests, builds, live project verification, database execution, deployment or new live infrastructure.

## General and specific logic

- Pin a specific Cloudflare SQLite Durable Object via the exclusive private namespace binding TALAWORKS_CANONICAL_ADMISSION and explicit 64-hex physical ID TALAWORKS_CANONICAL_ADMISSION_OBJECT_ID. The logical UUID TALAWORKS_CANONICAL_ADMISSION_ID must match persisted authority record and every private transition envelope. Object constructor checks its actual physical identity. No public route, idFromName fallback, dynamic object selection, implicit seed or reset. Fresh stub per transition with no retry. These are configuration names, not supplied or configured values.
- Retain existing canonical actor verification (provider user plus tw_c2_session) rather than accept an arbitrary verifier callback. Fixed identity endpoint and method restrictions, bounded body/timeout, existing gateway checks. Three pre-admission verification calls at two external subrequests each in the normal path; application-side verification counts within admitted scope. Existing local concurrency/rate limit still applies to initial auth. Does not establish globally bounded pre-auth.
- Cloudflare's published Free plan ceiling is 50 external subrequests per invocation, with separate Cloudflare service subrequest limits. Source ceiling reduced from 64 to 40, leaving ten external-call headroom, including the six canonical pre-admission identity requests. No retries or redirects; each admitted outbound call still requires its durable lease observation. The fixed provider upload URL inventory matches existing adapter path/query forms, rather than accepting arbitrary upload suffixes. Resource envelope is not measured; 40 calls is a defensive upper bound, not proof that every route fits, and hitting it quarantines work. CPU, memory, storage growth, request volume and provider limits remain unresolved. Public documentation consulted, no live project checks.
- Canonical request admission is not provider termination evidence. Unknown canonical mutation and physical capacity holds remain independent. No destructive cleanup, automatic release of unresolved work or new paid service. All 13D9J destructive recovery paths remain denied.

## Required production inputs and blocking decisions

| Area | Required evidence or explicit owner decision | Status |
|---|---|---|
| Database | Existing D2 schema and 13D7 machine foundation reconciled; exact owner/RLS/effective grants; consolidated migration approved and applied in correct order; no direct legacy mutation paths | Not established |
| Legacy cutover | Stop older Workers and direct SQL writers, revoke obsolete provider keys/sessions, inventory historical reservations and generations, preserve holds and identity history | Not established |
| Machine identity | Actual purpose-specific registered Auth subjects, reviewed token hook and role issuance; server-only credentials and scoped B2 keys, no service-role key fallback | Not established |
| Durable admission | Exclusive private SQLite namespace with pinned physical and logical ID, explicit offline seed of admission(id,value), chosen limit/lease, no public access or automatic bootstrap | Not established |
| Storage policy | Explicit global/destination limits, actual configured destination fingerprints, finite evidence retention and backup/restore freeze policy | Not established |
| Resource fit | Defensible Free-plan request, CPU, memory and storage envelope including full 10 MiB transfers and canonical history; no paid upgrade assumed | Not established |
| Cleanup | Keep destructive release disabled unless independent terminal proof and actual operator authorization can be established; accept eventual quota exhaustion or redesign requirement explicitly | Disabled |
| Activation | Existing serving boundary remains until preceding requirements can be enforced; final finished-product testing and corrective work not performed | Blocked |

No assertion that any listed live prerequisite exists; no fake issuer, proof service, credential, binding, readiness status or budget values. A new empty object must not substitute for a lost/rolled-back authority. Actual offline initializer or approved platform provisioning procedure remains required; source intentionally has no seed HTTP route.

## Architecture

```mermaid
flowchart TD
 U[Existing TalaWorks UI] --> A[Existing API-only production boundary]
 A -. storage remains disabled .-> B[Unregistered canonical serving candidate]
 B --> V[Fixed canonical actor verification]
 V --> L[Private pinned durable admission object]
 L --> C[Bounded per-request canonical runtime]
 C --> D[Canonical Supabase ledger]
 C --> P[Scoped B2 operations]
 D --> H[Retain unresolved capacity]
 L --> Q[Retain unresolved request slots]
```

## Cause and solution

A generic injected admission binding can select a different state owner; 64 external calls can exceed the intended Free-plan limit. Pin both logical and physical authority identity, use fixed native actor verification and tighten outbound resource and URL boundaries. These source changes cannot establish actual production permissions, resource fit or independent recovery evidence.

## Activation sequence (not executed)

1. Finish source-level preparation and document explicit go/no-go conditions (this increment).
2. Deployment owner resolves the database/identity/legacy cutover and provisioning prerequisites; select actual bounds and accept conservative cleanup availability. Preserve canonical records through any restore or rollback. No destructive cleanup without independent proof.
3. Only after prerequisites are established, prepare and apply the reviewed production migration and private binding/seed; confirm the API-only production entrypoint remains until a safe integrated entrypoint is available. Do not use the interlocked candidate as an executable migration or apply the historical fragments.
4. Enable only supported routes with an enforceable deployment boundary, then perform the finished-product testing requested by the owner and fix bugs. No manual change until functionality actually changes.
5. If any prerequisite remains unresolved, leave the existing production boundary unchanged. Do not label this project fully functional or ready for activation.

Public platform references:
- https://developers.cloudflare.com/workers/platform/limits/
- https://developers.cloudflare.com/changelog/post/2026-02-11-subrequests-limit/
- https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/

Untested inactive source; no production credentials, resource creation, state initialization, role changes or deployment performed.
