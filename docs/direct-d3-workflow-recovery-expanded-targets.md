# Closed D3 acknowledged-unpublished recovery and unfinished-session cancellation

## Goals and decisions
Expand the existing recovery queue and owner/operator chain to positively identified unpublished final objects and unfinished multipart sessions, including already acknowledged operations. Never resume applicant upload, publish stale attachments, or cancel a session with a finish spend. Reuse the immutable recovery/removal/evidence/settlement ledgers. Keep final-object deletion credentials separate from multipart cancellation credentials. No activation or provider calls.

## Cause / before and after
Recovery previously selected only unacknowledged dispatches. A confirmed but unpublished final write or a confirmed start/part could strand capacity. A private view now selects the exact last durable dispatch with its optional acknowledgment and requires all earlier multipart operations acknowledged. Recovery still rechecks actual provider evidence and matches any already known provider identity. Unfinished cancellation is authorized only for start/part recovery and no finish dispatch. A private target discriminator selects one cleanup action; browser cannot choose action or provider identity.

## Architecture
```mermaid
flowchart LR
 L[Last durable operation] --> F[Owner approval and freeze]
 F --> I[Read-only positive inspection]
 I --> R[Independent removal approval]
 R --> T{Authoritative target kind}
 T -->|Final| D[Exact generation deletion]
 T -->|Unfinished| C[Exact session cancellation]
 D --> E[Positive acknowledgment and exact absence]
 C --> E
 E --> S[Existing durable evidence and terminal settlement]
```

## Specific logic and sequence
1. Require inactive 79-table prerequisite and no recovery jobs. Private security-invoker view selects single dispatch or highest contiguous multipart sequence, with earlier acknowledgments required. Existing selector and queue share it. Existing owner/operator authorization, expired reservation grace interval and no-publication checks remain. Bind previously acknowledged provider ID in ordinary and recheck observe functions. No prior dispatch means no recovery candidate; claimed but unspent remains held.
2. Extend removal scope to start/part only when no finish dispatch exists, require positive scoped inspection and provider registry identity, and recheck known acknowledgment. Target kind final/unfinished and original SHA-256 derived privately. No new operations, routes, gates or tables; existing 79 tables / 66 metered / 35 signed operations / 22 endpoint candidates, one additional private view.
3. Extend existing positive-only cleanup adapter. For unfinished target require exact one matching unfinished session, optional same start marker, no final object or extra versions; check account/bucket/object, attempt session metadata and SHA-256. Only exact B2 cancel_large_file is permitted; require positive acknowledgment with exact account/bucket/object/provider ID, followed by empty complete versions and unfinished listings. For final target retain positive exact generation deletion and absence requirements. Already absent, unexpected finished session, ambiguous or missing acknowledgment, and pagination all fail closed. Same trusted quiescence prerequisite before/at/after mutation, single durable spend, one mutation, no retry.
4. Select distinct injected multipart cleanup catalog only for authoritative unfinished kind. Existing B2 multipart cleanup capabilities require writeFiles; ordinary transfer worker receives no such cleanup key, outer cleanup lane permits only bounded cancellation/deletion and read-list calls, inner adapter permits only exact selected mutation. No default provider configuration. Evidence HMAC binds target kind and positive result. Existing durable evidence and terminal settlement only release after exact positive acknowledgment plus verified absence and zero remaining reserve.
5. Next: committed attachment removal lifecycle and noneditable abandoned reservation policy, genuine read-only inspection credentials and trusted quiescence, workflow admission/owner configuration and frontend. Consolidated tests/fixes after source completion.

## UI and limitations
Existing design reused later, no UI/manual change or original filenames. No tests, CI, builds, migration, grants, credentials, provider calls, cancellation/deletion or deployment. Inactive source only. SQL/TS dependency and compatibility, concurrency, actual provider behavior and quiescence remain unverified. Unknown finish never falls back to session cancellation; missing evidence, expired/changed-session jobs, claimed-unspent and stale published objects remain held. This recovers unpublished acknowledged objects for approved removal, not publication. No operational success claimed.
