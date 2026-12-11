# Closed D3 provider roles and quiescence attestation verification

## Goals / decisions
Make recovery inspection accept only provider read/list credentials, expose only read/reconcile methods, and separate final deletion and multipart cancellation catalogs. Replace unchecked cleanup quiescence booleans in serving/runtime with challenge-bound independently signed attestations. This is a verifier and integration boundary, not an implementation of distributed provider quiescence itself. No live credential acquisition, provider action, registration or gate activation.

## Before / after and cause
B2 inspection reused transfer authorization requiring writeFiles, although the HTTP lane denied mutations. The shared access factory now has an explicit inspection capability policy; generation reader and multipart reconcile implementation are reused rather than duplicated. Recovery uses a role-specific catalog instead of the transfer catalog. Cleanup previously accepted an injected boolean; the candidate now validates a pinned Ed25519 issuer and fresh target/session-bound proofs and binds verified proof digests into terminal evidence.

## Architecture
```mermaid
flowchart LR
 T[Ordinary transfer worker] --> W[Transfer credentials]
 I[Inspection worker] --> R[Read/list only credentials]
 C[Cleanup worker] --> D[Distinct final / multipart cleanup credentials]
 A[Independent trusted fencing authority] --> V[Challenge-bound signature verifier]
 V --> C
 C --> E[Positive removal evidence including quiescence digest]
```

## Specific logic and implementation
1. Preserve legacy B2 access policy via compatibility wrapper. Inspection requires readFiles, listFiles, listBuckets, optionally listAllBucketNames; reject all other capabilities, wrong private bucket, account, prefix and duplicate capabilities. Shared exact generation reader exposes no put; multipart read-only wrapper exposes only reconcileStart/Part/Finished and internal write path fails closed. Existing D2/ordinary D3 upload/download behavior unchanged. Recovery exact bucket lookup and existing inner/outer endpoint allowlists remain.
2. Private role-specific catalog entries {role,mode,config}; max 32 entries, unique destination and account/key identity per catalog, exact destination fingerprint; no browser-supplied selection. Inspection source only inspection role, final cleanup only cleanup role, unfinished cleanup only multipart-cleanup role. Reject shared account/key ID across the two cleanup catalogs. Actual B2 key capability check remains mandatory; role labels do not establish provider permissions. Multipart cancellation still requires provider writeFiles as already documented, so its separate worker key and exact mutation lane are necessary. No ordinary worker cleanup secrets. Cross-process key custody and real secret provisioning are still deployment responsibilities.
3. Independent authority must attest exact durable writer fence, positively drained earlier writes and no out-of-band writers for the exact removal target. Pinned Ed25519 SPKI public key only in cleanup worker, no signing key. Per-check unique UUID challenge, target digest, issuer, actor/session, fence ID, signed domain-separated payload; strict shapes, canonical base64url signature, bounded 4 KiB payload, 5s authority deadline through serving, freshness <=30s, fence covers approval expiry and remains durable. Reject changed target/fence, session, expiry, malformed or negative attestation, errors. No fallback boolean or elapsed-time proof. Authority must actually enforce distributed fencing and account for provider-side requests; signatures alone do not prove those assertions true.
4. Verify before spend, before inspection/deletion, immediately before exact mutation and after post-removal absence; adapter returns digest of its three distinct signed proofs, terminal HMAC binds it. Same fence and original operator throughout. Missing/mismatched proof blocks further action; uncertain spend/deletion retains capacity. No retry. Existing signed RPC schema and ledgers unchanged (81 proposed tables, 68 metered, five reserves, 39 operations, 26 endpoints). No new database migration needed in this step.
5. Next: actual trusted deployment fencing authority integration and consolidated dependency review, workflow admission and owner configuration, frontend, consolidated tests/fixes. Where no trustworthy provider-side drain guarantee is available, cleanup must remain disabled rather than fabricate an attestation.

## UI and limitations
Existing UI and manual unchanged; no original filename. No tests, CI, builds, database access, migrations, grants, credential acquisition, live provider requests, removal or deployment. Source candidate only. No real authority endpoint, private signing material or provider-side drain/fence evidence configured. No claim of proven distributed quiescence, runtime isolation or tested compatibility; actual capabilities, cross-worker custody, trust roots and SQL/TS integration require review. All activation gates remain disabled.
