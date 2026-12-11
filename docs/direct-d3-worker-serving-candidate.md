# D3 worker admission and single-transfer serving candidate

## Goal and decision
Add an exact inactive D3 single-transfer route and serving composition, reuse the existing request admission broker, body normalization and response bounds, and keep D2's route/outbound inventory unchanged. Choose a nested organization/group/application/visit/step/submission/field/reservation path with three explicit revision headers. This is a proposed API contract, not an existing published endpoint. No app entrypoint or capability activation.

## Before / after and cause
Before: the D3 provider runtime required injected bounded transport, and the worker broker only recognized D2 routes. After: optional D3 candidate recognition in the same broker, separate exact D3 outbound policy, strict binary framing and a closed serving factory. A combined composition shares one broker's concurrency and actor counters. Existing D2 callers without the option behave as before.

## Architecture
```mermaid
flowchart LR
 E[Candidate D3 POST] --> F[Exact route, revisions, CORS and framing]
 F --> A[Verified session and shared admission]
 A --> N[Bounded body normalization]
 N --> R[Owned D3 transfer runtime]
 R --> Q[Fixed signed private RPC lane]
 R --> B[Scoped single B2 lane]
 R --> P[Minimal receipt]
 D[D2 serving] --> A
```

## General and specific logic
- Exact lowercase UUID path; no query, content encoding, competing transfer framing or filename metadata. Require octet-stream and explicit length 1..5,000,000 bytes, three bounded revisions and bearer auth. Use existing body normalizer only after admission. CORS limited to configured frontend origin. Only POST and its OPTIONS preflight. No reserve, download, multipart, recovery, receipt lookup or generic proxy added.
- CandidateReviewed defaults false; no serving registration, no worker capability expansion, and SQL gates/ACLs remain closed. Injected real-user verifier, rate-limit function and request-owned secret/config source must be supplied by a later trusted composition. No actual credentials, remote calls or environment changes.
- Combined factory shares the existing 8 in-flight / 2 heavy / 64 outbound / 120-second local broker between D2 and D3; D3 is classified as heavy write. Separate entry rate limits still have their own local counters. These are source bounds, not measured distributed capacity. SQL budget remains distributed authority. Verification callbacks are bounded by the broker but not charged as outbound calls, as in existing D2.
- Narrow D3 RPC lane permits only fixed workflow wrapper and exact operation envelope, with same pinned bearer and bounded responses. Provider lane allows authorization, private bucket metadata, upload URL, one single upload (inner provider runtime enforces one-use) and exact-generation read (inner runtime binds generation). No provider deletion, list-files, multipart or redirects. Responses collected under deadline and bounded before delivery.
- Only minimal committed receipt JSON returned, fixed CORS/security headers; errors sanitized. No provider target, credentials, filename or raw SQL/provider error. A failed response never releases durable capacity or automatically retries a transfer.
- Existing 66-table / 53-metered / five-reserve source inventory unchanged. UI/manual unchanged.

## Implementation sequence
1. Inspect existing broker, request framing, provider and private transport contracts.
2. Add exact D3 route parser and outbound policy, extend broker via opt-in.
3. Compose admitted D3 runtime and shared D2/D3 serving candidate without mounting it.
4. Reconcile workflow attachment form state, reservation/receipt metadata and owner publication/configuration; add authorized retrieval and recovery/multipart design. Reconcile trusted production composition and exact DB prerequisites before any gate change.
5. Complete remaining frontend/backend features, then consolidated testing and correction.

## Limitations
No tests, CI, build, database access, migrations, deployment, grants, key provisioning or provider calls initiated. Unmounted candidate only. Actual Worker edge content-length handling, runtime Node compatibility, source type correctness, upstream response behavior, session verification binding, credentials and SQL dependencies unverified. The proposed URL/header contract still needs frontend alignment. D3 reserve and receipt-only serving, form attachment semantics and capability activation remain unfinished.
