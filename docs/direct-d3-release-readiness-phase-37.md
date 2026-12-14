# D3 release readiness — phase 37: multi-revision signed persistence

## Verified baseline
CI run 49374049002 on eea830151a703a95ebf1d2baa62912102ab310bd passed both Node matrices (547/547 each, zero failures/skips) and all six PostgreSQL suites including actual Ed25519 signed full-manifest readback. New changes below require their own run.

## Goal and decisions
Extend the existing signed fixture rather than create another independent model. Generate a second real test-key signed revision using the same in-memory issuer as revision 1. Append one new credential-root journal event and two registry allocations without rewriting the predecessor. Persist two competing attempts for revision 2, one committed and one retained unknown. Reuse existing synthetic private cluster, no live authority.

## Before / after
| Concern | Before | Change |
|---|---|---|
| Signed history | One revision | Two revisions with exact predecessor FK |
| Snapshot generation | Fixed one | Immutable monotonic synthetic snapshot references |
| Signed candidate | Full mixed lane genesis | Full predecessor replay and append-only successor |
| Unresolved publication | One committed attempt | Competing unknown attempt retained |
| Recovery | Single readback | Prior persisted signed record plus actual successor bytes |

## Architecture
```mermaid
flowchart LR
 A[Independently pinned genesis] --> B[Signed revision 1]
 B --> C[Append joined event and registry claims]
 C --> D[Signed successor review]
 D --> E[Generation registration and competing submissions]
 E --> F[Atomic next revision CAS]
 F --> G[Restart: both records and retained unknown]
 G --> H[Full TypeScript chain verification]
```

## Specific logic and implementation
1. Extend shared test fixture using the same synthetic key, exact prior registry prefix and existing joined history; append credential-root event and its independent journal commit. Derive new registry coverage and joined manifest, pin prior signed record digest, sign revision 2. Test the actual joined publication preparation and reject missing predecessor snapshot.
2. Save two public review inputs in private temporary files, no key persisted. Generate distinct attempt proposals for the same reviewed successor, generation 2. Re-read first committed bytes from SQL and replace predecessor in the second verification input; verify exact signed record, full history and historical recovery for both successful and unknown submissions. Synthetic clock unchanged in purpose.
3. Generalize existing signed fixture with immutable snapshot reference rows, anchor/head locking and consecutive generation registration. Initial generation must match immutable anchor; next generation requires preceding published revision and strictly growing registry count with changed registry and snapshot digests. Submission derives current head and generation, checks exact record/proposal metadata, and stores exact attempt/revision/predecessor/generation. Published revision has exact composite FK to attempt and exact prior revision/digest FK; monotonic high-water and deferred publication checks retained. Revalidate generation and predecessor at publish. No independent snapshot materialization or signature validation inside SQL; fixture owner can bypass function paths. The registration constraint is a narrow test protocol (generation equals published revision at advance), not general production allocation policy.
4. Preserve original signed genesis tests; register generation 2, stage competing attempts, inject rollback, observe concurrent lock contention, retain losing attempt, reject mutation/head rollback, controlled restart and recover both signed revisions and unknown competitor using actual bytes. No operational retry, tombstone or live signer.
5. Automatic CI must confirm actual execution; local supported Node and PG16 unavailable. Source assertions and repository hashes only for new implementation. After green, address independent durable trust pin advancement and materialized snapshot provenance, publication inventory retention, complete allocation and provider authority before considering application integration.

Existing UI and manual unchanged; no live migrations, credentials, provider operations or deployment. All eleven guards false. Release NO-GO.
