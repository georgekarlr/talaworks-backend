# D3 provider and closed private transport composition

## Goal / decisions
Connect the existing request-owned D3 state machine to a single private B2 write, positive provider evidence and verified publication. Reuse the existing private object store, destination fingerprint and binary ownership boundary. Add a fixed revoked invoker SQL candidate and bounded request-owned transport. No live credentials, grants, provider calls, routes or activation.

## Cause / before and after
Previously the D3 runtime had injected spend/observe/reader/transport interfaces but no composed provider write path. It was possible for a caller of the internal runtime to supply untrusted positive evidence. The new higher-level composition owns the binary handle, selects the destination authoritatively, derives the operation intent from the pinned claim, accepts only a successful durable spend, and derives the observation exclusively from the existing B2 adapter's validated response. The raw runtime remains internal; no browser should receive its claim or observation methods. The fixed transport candidate uses the existing signed private dispatcher without expanding the D2 RPC inventory.

## Architecture
```mermaid
flowchart LR
 B[Owned binary handle] --> R[Selected D3 runtime]
 R --> C[Claim and durable spend]
 C --> W[One scoped B2 put]
 W --> O[Positive observation]
 O --> V[Exact generation readback]
 V --> P[Minimal committed receipt]
 R -. fixed revoked RPC .-> S[Private signed dispatcher]
```

## General and specific logic
- The existing 5,000,000-byte single limit remains. One-use copied body handle, exact length and SHA-256 check against authorized claim. Catalog derived from injected managed/BYOS transfer config, never browser config; exact fingerprint check. No fallback destination.
- Existing B2 adapter verifies account, bucket privacy, prefix, capabilities, upload URL, exact object name, length, SHA-1 and provider response. Additional scoped HTTP lane permits only authorization, bucket metadata, single upload preparation, one upload and exact positively observed generation read. It accepts the adapter's existing redirect:error and forwards manual/no-store, rejecting redirects. Provider body/metadata bounds remain those of the existing B2 adapter; the outer host must supply bounded deadline-aware HTTP and admission. No delete, multipart or listing operations.
- Derive keyed intent/result digests from internal claim and provider response. Require successful spend before write. Missing acknowledgment, abort, mismatch or failure never permits automatic retry. Unresolved spend remains held. No recovery mutation. The publication runtime repeats authorization and target reads and verifies exact SHA-256 before signed publication. No raw generation or credentials returned.
- Fixed SQL invoker wrapper is revoked from every external role and dispatcher remains closed; no privilege delegation. Fixed TS transport requires existing server-provided user authorization and publishable key, exact project, pinned actor/session, bounded response, 10-second deadline and at most twelve sequential calls. This is not installed or mounted; existing D2 worker outbound policy intentionally does not recognize this RPC. Future serving must bind the actual user authorization, authorized destination catalog and bounded provider HTTP.
- No new tables; prior proposed 66-table / 53-metered / five-reserve inventory remains. Existing hard-off guards and capacity retention unchanged.

## Implementation steps
1. Review actual B2 adapter and signed D3 interfaces.
2. Add closed fixed RPC candidate and bounded transport.
3. Add request-owned one-use binary composition, scoped provider write and internal positive observation, reuse verified publication.
4. Reconcile actual role delegation, signed wrapper, worker admission/route integration and bounded transport, without enabling gates. Finish workflow form attachment state, owner configuration, access projections, multipart and recovery.
5. Complete remaining product source before consolidated testing and fixes.

## UI and limitations
Reuse current workflow form UI and manual; no filename display or user-visible change. No tests, CI, builds, database access, migrations, grants, credential provisioning, provider calls or deployments initiated. All new code is unmounted and unverified. Existing hard-off transfer gate and revoked wrapper prevent successful live transfers. The runtime requires trusted injected credentials, signer, verified session, transport and bounded provider HTTP; the prior provider and SQL compatibility, actual deployment dependencies and recovery remain unresolved. No end-to-end acceptance claim.
