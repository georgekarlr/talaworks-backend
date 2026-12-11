# D3 workflow form attachment completion candidate

## Goals and decisions
Use durable, verified published attachments for visible field completion instead of accepting attachment answers or browser-supplied counts. Preserve generic legacy scalar and conditional validation, immutable submission state, and existing bound/advanced admission guards. Keep a separate completion gate constrained false. Hidden committed attachments remain retained and charged, but do not satisfy visible completion. No deletion or automatic release.

## Before / after and cause
Existing legacy and conditional answer validators explicitly reject completion of any attachment-bearing form. Bound units now have a separate row-scoped validation path through the existing workflow_unit_visibility call used by save and child guard. The scalar validator is adapted from actual source and retains all scalar requirements, answer-size limits and exclusion of attachment answers, while allowing a meaningful visible publication to satisfy meaningful submission. Unbound units still use the old behavior. Bound units record visibility even for nonconditional forms (all fields visible).

## Architecture
```mermaid
flowchart LR
 F[Sealed form] --> V[Visibility projection]
 A[Scalar answers] --> V
 R[Immutable reservation and publication] --> C[Exact visible field counts]
 V --> C
 C --> S[Scalar and attachment completion]
 S --> U[Existing save and child guard]
 U --> P[Immutable submitted visibility]
```

## General and specific logic
- Candidate requires inactive pre-state, no existing bound versions or publications and both previous hard-off gates. New separate completion gate constrained false; bound drafts can validate source-level field policy but completion remains unavailable. No relaxation of existing advanced admission, visit, lifecycle or transfer guards.
- Use the canonical sealed form and existing conditional projection; reject hidden scalar answers. Nonconditional bound form emits all visible IDs and empty hidden list. Count only visible attachment fields. Count chain joins receipt, attempt, positive observation, exact destination generation registry, publication and zero remaining completion hold. Exact org/group/version/visit/step/unit/form/destination/field and publication revision, MIME and max-byte checks required. Reservation alone, unknown or expired uncommitted attempt never satisfies minimum. Requiredness follows sealed minFiles; optional visible fields may be empty. MaxFiles enforced for counted publications. Existing reservation guard still counts ALL reserved rows for its own capacity.
- Attachment-only forms can satisfy meaningful submission via a visible publication; generic unbound validator unchanged. Hidden committed files remain private retained metadata and must not be presented as part of submitted attachment data. No removal or re-reservation semantics introduced. A draft edit may change visible counts without altering publication identity. Later read projection must use sealed submitted visibility and publication revision, not current conditional inputs.
- Existing save_submission and guard_child call the replaced visibility function and keep their exact revision/state/official chat transitions. Bound submitted/accepted units require matching visibility snapshot. No new tables; proposed inventory remains 66 / 53 metered / five reserves. No extra accounting rows beyond existing data_intake_gate column.

## Steps
1. Inspect actual legacy and conditional validators, reservation guard and publication identity.
2. Add private bound scalar validation and row-scoped attachment count validation, gated completion, route through existing visibility function.
3. Add authorized attachment projection for draft/submitted/accepted views and reservation/receipt metadata, read-only download verification and stale/hidden visibility handling. Reconcile completion reserve timing and actual database dependencies.
4. Reconcile bound workflow admission and owner configuration without weakening hard-off guards; finish multipart/recovery and frontend functionality.
5. Consolidated tests and corrections after product implementation.

## UI and limitations
Existing UI and manual unchanged because no user-visible behavior is activated. No filename disclosure. No tests, CI, build, database access, migrations, grants, credentials, provider calls or deployment. Source-only candidate; actual SQL dependency, lock order, form projection constraints, trigger timing, permissions and behavior remain unverified. Hidden file management and historical attachment read projection, D3 reserve serving, and admission remain unfinished. Completion gate intentionally prevents successful bound submissions; this is not operational acceptance.
