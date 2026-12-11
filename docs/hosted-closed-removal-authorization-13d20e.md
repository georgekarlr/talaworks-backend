# 13D20E — closed stored-file removal boundary

## Goals and decisions
Reuse shared PostgreSQL, actual users, RLS and the existing immutable transfer ledger. No machine login, infrastructure billing/usage/plan inspection, backup, isolated database or CI. Do not delete any real file or activate storage in this increment. Narrow first supported destructive scope: published canonical applicant attachment in an unsubmitted draft, with complete acknowledged dispatch history. No submitted documents, released staff outputs, uncertain writes, legacy multipart or bulk deletion.

## Before / after
Before: unused cancellation only, attempted file charge retained. After: a private RLS job table and fixed request, independent owner approval, one-use administrative spend, and positive/unknown observation transitions. A request marks the draft attachment pending and invalidates the previous revision. Existing submit guards prevent a pending attachment from being submitted. Approval requires a different active organization owner, expires after five minutes, and is rechecked at spend. A one-use dispatch requires independently established writer/quiescence evidence; the administrative reference is not itself proof. The private provider adapter uses a separate list/delete-only key and verifies exact private account, bucket, object, generation and bytes, checks a complete scoped listing before deletion, requires an exact delete acknowledgement, and checks scoped absence afterward. A pre-existing absence or ambiguous result stays unknown. No provider retries. The adapter only accepts a durable spend result; its local set alone is not distributed authorization. All functions remain closed and unregistered. Actual provider invocation and trustworthy settlement transport are absent.

## Architecture
```mermaid
flowchart LR
 U[Applicant draft owner] --> R[Private removal request]
 R --> A[Distinct active organization owner]
 A --> S[One-use administrative dispatch]
 S --> D[Exact B2 version deletion candidate]
 D --> O[Positive / unknown observation]
 O --> H[Charge retained until finalization]
 X[Uncertain upload] --> I[Existing read-only recovery candidate]
```

## Implementation sequence
1. Install private immutable job state machine, scoped lookup, request/approval and admin spend/observation. No grants or active jobs.
2. Add provider exact-version deletion adapter; keep unknown terminal and retain existing attempt history. No actual deletion.
3. Remaining: wire user-session RPC and trusted operator execution; replace the historical machine-dependent inspection runtime with real-user scoped evidence collection; independently establish exclusive writer/quiescence and approved retention policy; integrate paid-term admission and all cleanup accounting. A job is not a deletion proof. Complete a narrow evidence-based atomic release transition before allowing any deletion dispatch in production. Existing retained-charge trigger remains unchanged. Expired approval, abandoned request and unknown dispatch need explicit reconciliation workflow; no automatic reapproval/retry.
4. Connect actual B2 credentials, payment fulfillment, quota hard enforcement and production entrypoint; final integrated testing.

## UI
Existing attachment panel continues cancellation-only until this workflow is fully connected. Future UI uses existing neutral labels and confirmation pattern, shows pending owner approval and unknown state without original filenames. No deployed user behavior or manual change. No actual provider actions, tests, builds, CI, post-migration checks or paid resource changes. Runtime and SQL behavior untested; the new removal job is currently internal control metadata, not yet integrated into tenant logical byte accounting.
