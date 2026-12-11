# D3 workflow attachment transfer and publication contract

## Goals and decisions
Preserve existing D3.6 reservation ownership, immutable reservation receipts, sealed field rules and independent workflow revision semantics. Add typed source contracts and a read-only verification composition, not an operational upload path. The current D2 ledger supports only applicant/output reservations; D3 has a distinct workflow unit/field identity. Never synthesize a D2 data_submission or silently reuse a slot ID. Keep current UI, manual, accounting and disabled features unchanged.

## Before / after and cause
Before: D3 reservations had immutable metadata, a receipt marker and a permanent destination charge, but no binary claim/receipt contract. The D2 registry has a CHECK on applicant/output and two existing reservation-specific triggers; no D3 global object identity or canonical attempt linkage. After: strict workflow scope/input and existing reservation receipt parsers, a separate internal stored-target contract and a proposed minimal publication receipt projection, plus read-only exact-generation verification using the shared integrity verifier and request scope. The code accepts only injected private read ports. The new publication transaction is an interface, not a working database operation.

## General and specific logic
- Pin organization, group, application, visit, step instance, submission unit and field, plus visit/step/unit revisions. Reuse existing 10 MiB staging ceiling and attachment MIME policy. The existing reservation response increments visit/unit revisions and preserves step revision; it is not an upload ticket.
- Future stored target must match the exact request, verified actor/session, reservation, attempt, destination mode/fingerprint and immutable object/generation. Reject unknown fields and malformed values. The target is internal and must not be accepted from a browser or returned to it.
- Read-only publication preparation rechecks actor/session before each target lookup, binds the selected reader to the destination, verifies exact byte count and SHA-256 with the shared verifier, and repeats the authorized target lookup before returning internal evidence. No write, claim, spend, provider credential, retry or publication occurs.
- Future publication receipt design increments visit and unit revisions, leaves step revision unchanged and exposes only attachment/reservation/unit/field identifiers, byte count, declared MIME and committed state. This is a proposed contract, not the existing SQL response. A future private transaction must recheck all current authorization/visibility and persisted observation, commit the receipt and revisions atomically, and implement exact replay semantics. Integrity verification is not malware detection or proof of current database authorization by itself.
- Current D3 metadata remains in the existing 48-table logical meter and destination charge function. No new database table, charge, reserve or cleanup operation in this increment.

## Architecture
```mermaid
flowchart LR
 R[Existing D3 reservation] --> S[Workflow-specific scope contract]
 S -. future durable claim and observation .-> T[Private stored target]
 T --> V[Shared exact-generation verifier]
 V --> E[Internal evidence / repeated target check]
 E -. future atomic publication port .-> P[Minimal workflow receipt]
```

## Implementation sequence
1. Reuse actual D3.6 reservation projection and exact ownership fields.
2. Add independent workflow transfer request, stored-target and receipt contracts and injected read-only verification preparation.
3. Reconcile shared global object registry across D2 and D3, including collision detection and existing rows, before any workflow binary claims. Design a dedicated workflow attempt linkage, bounded admission, positive observation, recovery and immutable publication. Existing D2 generated reservation-kind and foreign-key constraints cannot support this unchanged.
4. Reconcile sealed-version destination binding at publication: existing publication signatures leave it null; do not retrofit sealed versions or relax the immutable rule. Complete authenticated workflow attachment contracts and integrate logical metering/completion reserves for any new durable relations, retaining the hard-off constraint.
5. Integrate remaining backend/frontend functionality and only then perform consolidated testing and corrections.

## UI and limitations
Reuse the existing workflow form and attachment UI. No filename disclosure, public endpoint, capability activation or guide change. No tests, CI, build, database access, migrations, external provider activity, credential changes or deployment initiated. The read-only preparation is unmounted and requires trusted target/reader implementations. The proposed receipt and exact replay, global object uniqueness, D3 claim/spend/observe/publication SQL, destination binding writer, new accounting relations and final runtime behavior remain unresolved. No claim of end-to-end transfer availability.
