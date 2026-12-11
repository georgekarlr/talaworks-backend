# Direct canonical transfer composition — stage-1

## Goals and decisions
Consolidate the existing single-file and multipart transfer orchestration and reusable binary ownership boundary. Keep new runtime source unregistered. The new path only accepts an injected request-owned user storage port; remove the historical machine client fallback rather than reintroduce obsolete authentication. Reuse the existing bounded object store, integrity checks, and private provider adapter. No configuration discovery, provider credential changes, API deployment, or database operation.

## Before / after and specific cause
Before: user-session domain repositories existed on stage-1, but canonical binary orchestration still lived in the historical draft with a choice of user port or machine-token client. After: the canonical single/multipart implementations use a fixed RPC port exclusively; the existing source-only provider attempt boundary is preserved unchanged. The shared request scope gates both domain and binary calls, revalidates the pinned actor/session and manifest, and combines operation and request cancellation. Two separate one-use owned-body boundaries prevent accidental cross-domain or repeated consumption. Existing buffer copying is preserved; no zero-copy or throughput claim.

## Architecture
```mermaid
flowchart TD
 U[Future verified request] --> S[Shared actor/session scope]
 S --> D[Domain repositories]
 S --> B[Canonical single/multipart orchestration]
 D --> R[Fixed user RPC port]
 B --> R
 B --> P[Existing provider attempt boundary]
 R -. closed until integration .-> L[Canonical database ledger]
 P -. future broker-scoped transport .-> O[Private object storage]
```

## General and specific logic
- Canonical single-file flow: reuse receipt lookup, exact claim, durable dispatch authorization, provider observation, verified readback and publication; do not repeat uncertain writes.
- Canonical multipart flow: reuse authoritative progress, ordered part geometry and integrity validation, existing acknowledged-part handling, finish and verified commit. Persisted state belongs to the database, not the client or process.
- Preserve the current temporary 10 MiB staging bound. The multipart interface is not proof of support for larger end-to-end files.
- Runtime shares one local concurrency scope across domain and binary calls. Distributed admission is still a separate dependency; cancellation and lost acknowledgments do not prove an external mutation was rolled back.
- Both binary collectors are server-internal; a future HTTP adapter must enforce request size and ownership before handing off a sealed body. The injected RPC port must be bound to the same verified request, and the provider transport must be broker-scoped; this composition does not establish those facts independently.
- Do not mount routes or connect live providers in this increment. The internal domain download targets still need a verified download/HTTP response composition before serving.

## Implementation sequence
1. Preserve the original owned-body and provider-attempt source blobs from 061cdae4fd9b6907623b73e5d57b55412edda2fc.
2. Adapt canonical single/multipart orchestration to the transport-independent RPC contract, removing machine configuration branches.
3. Compose the domain and binary operations under one request scope with bounded owned-body collectors.
4. Consolidate scope selection, recovery, distributed admission and verified download handoff, then integrate API routes and remaining frontend functionality.
5. Finish product implementation, then perform consolidated testing and fix actual errors.

## UI and manual
Retain existing attachment, staff output, multipart and Capacity & Billing interfaces. No user-facing behavior change, new filename exposure, or user guide edit in this increment.

## Limitations
No intermediate tests, CI, build, database migrations, provider operations or deployment initiated. Imported draft orchestration and new composition are not runtime-verified. Existing database wrapper/role compatibility and user-scoped provider transport integration remain unresolved. This is implementation source, not operational storage availability.
