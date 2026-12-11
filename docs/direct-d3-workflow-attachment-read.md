# D3 authorized attachment pages and verified retrieval

## Goal and decision
Add private per-field attachment pages and exact download target reads, reusing existing applicant/history and staff-step authorization. Use current visibility for editable applicant units and immutable submitted visibility for submitted/accepted units. Deny staff drafts, cancelled units and historical drafts. Keep existing details and UI unchanged; no filename display. Add a separate read gate constrained false.

## Cause and before/after
The completion candidate counted durable publications but had no authorized read model. New private SQL functions authorize the exact unit/field and current unit revision, derive visibility, project only committed records through the same durable evidence chain, and return bounded pages or internal exact download targets. Separate read runtime checks strict projections and binds a trusted descriptor before reusing verified download.

## Architecture
```mermaid
flowchart LR
 A[Current applicant or assigned staff] --> S[Existing current/history scope]
 S --> V[Visible attachment field]
 V --> P[Immutable published records]
 P --> L[Minimal paginated metadata]
 P --> T[Internal exact-generation target]
 T --> H[Readback hash and repeated authorization]
 H --> D[Filename-free download]
```

## General and specific logic
- Exact existing workflow visit/history scope and current staff assignment, unit revision, sealed version/form and field. Current draft visibility computed from answers; completed snapshot recomputed for consistency then used as authority. Read does not invoke completion gate or require files to be uploaded again. No staff or historical draft metadata. Hidden/cancelled fields inaccessible.
- Only publication joined to reservation receipt, attempt, observation, generation identity, settled hold and exact unit/form/destination/field with MIME/size policy and publication revision. Keyset page size 1–50 by UUID, minimal item fields, no provider ID or original filename. Page may include retained committed records even when destination currently unavailable; download independently denies unavailable binding.
- Internal target includes exact revision, mode/fingerprint, generation, bytes and digest; strict parser rejects extra fields, wrong scope and untrusted descriptor. Request runtime uses one operation, pinned verified user/session, bounded manifest, injected private read ports. Shared download buffers and hashes exact bytes, repeats authorized target lookup including scope/binding, emits fixed attachment response without filename. No provider write or fallback.
- Existing SQL detail response shape, D2 code and signed operation inventory unchanged. Future signed read operations and authorized destination discovery (including staff/history), exact serving routes, read-only bounded provider adapter and frontend alignment remain required. No new tables: existing proposed 66/53/five inventory unchanged.

## Implementation steps
1. Inspect actual conditional detail, history scope and staff assignment rules.
2. Add closed read gate, authorized unit/field helper, private row projection, page and target functions.
3. Add strict page/target contracts and injected read runtime using shared verified download.
4. Reconcile signed read operation inventory, trusted read-only provider transport, reservation/receipt metadata and HTTP endpoints; then remaining multipart/recovery and frontend.
5. Complete product source before consolidated testing and correction.

## Limitations
No intermediate tests, CI, builds, database access, migrations, grants, provider calls or deployment initiated. All new code is inactive and unverified. The read functions are revoked and the read gate prevents successful calls. SQL compatibility, query plans, snapshot consistency, provider credential restrictions and actual serving remain open. No user manual update because user-visible behavior has not changed.
