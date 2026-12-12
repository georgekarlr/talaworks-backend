# D3 writer-drain inventory — inactive review candidate

## Goals and decisions
Continue the writer-fence boundary review by inventorying all canonical admitted dispatch spends for an immutable recovery job, not merely the latest recoverable operation. Preserve existing signed dispatch/observation records, object identity, storage budget lock and recovery freeze. Do not add a parallel lock, a completion table without accounting review, a trusted signer, an HTTP route, a credential or a grant. No new frontend UI, user manual change or activation.

## Specific cause and solution / before and after
The existing workflow_recovery_operation_v1 view intentionally projects the latest recoverable operation. It is not a complete writer admission inventory. Ordinary provider observations are useful evidence of acknowledgment, but neither an observation nor the recovery job proves that all admitted provider requests have finished or that external writers are excluded. The new private review-only function workflow_writer_drain_inventory_v1(uuid) enumerates the entire canonical single or multipart spend sequence with exact matching observation presence and explicit unverified physicalDrain/externalWriters fields. Even fully acknowledged operations never become a positive drain assertion. Missing observations are retained rather than filtered out. The function is not a drain authority and cannot issue a cleanup permission.

## General and specific logic
- Install only after the inactive contract reconciliation candidate, with bounded installation locks, postgres current/session user, all workflow flags false, and database quota enforcement disabled. At invocation require postgres current/session user, read committed isolation, origin replication mode, and the same disabled gate/quota state. Use the existing canonical storage budget lock. Require all five existing recovery freeze triggers to be present and enabled. These checks are source-only and do not yet prove database locking/concurrency behavior.
- Match job, attempt, organization, reservation, object, destination, canonical object registry and current physical binding. Read both canonical dispatch ledgers. Reject cross-kind records, invalid sequence geometry, duplicate operation IDs and a changed latest operation/intent digest. Preserve all one-to-four spends (single put or multipart start/part/part/finish prefix), including missing acknowledgments at any position. Match each observation on the exact operation, attempt, organization, destination and intent digest (plus multipart sequence). This is a ledger inventory, not a discovery of out-of-band provider writers.
- SECURITY INVOKER and explicit execute revocation for PUBLIC and existing app/service roles. No public dispatch entry, no provider coordinates, credentials, original filenames or raw provider evidence. The function does not insert, update or delete application data. The TypeScript parser remains private and unmounted, checks exact key sets, independent expected scope and latest tuple, ordered operation IDs and geometry, and freezes a normalized copy. Reject authority assertions, malformed/sparse arrays and unexpected fields. No runtime consumer or grant.
- Physical writer drain remains unverified even when all canonical observations exist. The database freeze bars subsequent ledger admissions, not necessarily in-flight provider writes or issued upload capabilities. Do not infer completion from missing objects, inspection, expiry, crash or elapsed time.

## Architecture
```mermaid
flowchart LR
 S[Single put spends] --> I[Review-only canonical writer inventory]
 M[Multipart start / part / finish spends] --> I
 F[Recovery job and canonical freeze] --> I
 O[Matching immutable ledger observations] --> I
 I --> P[Strict scope and operation parser]
 P --> H[Physical drain and external writers UNVERIFIED]
 H -. requires future independent proof .-> D[Durable positive completion protocol]
 E[Credential isolation and capability inventory] -. unresolved .-> D
 D -. future reviewed service only .-> A[Independent authority / existing verifier]
```

## Next implementation sequence: durable completion protocol
1. Prove complete canonical spend enumeration and freeze ordering in a disposable database. Test pre-freeze committed and uncommitted spends, post-freeze rejection, missing or disabled freeze trigger, wrong scope, mixed-kind records, changed binding and all multipart prefixes. Confirm ACLs and that the function never returns positive drain status. Extend writer ingress review to physical aliases and every credential/capability issuance path; reject unsupported paths rather than assume complete coverage.
2. Specify a separate append-only completion evidence record bound to the exact canonical physical identity, attempt, operation ID, intent digest, sequence, admitted writer identity and independently verified positive terminal outcome. Distinguish an admitted but unresolved operation from an independently confirmed terminal completion. An operation with an uncertain response, timeout or crash remains unresolved; a local completion flag, ordinary observation or inspection alone cannot become a drain record. A late ordinary observation cannot be written through the frozen path. Review authority ownership, authenticated evidence origin, idempotency/conflict handling, immutability, row-level access, quota accounting, completion reserve sizing and retention before introducing any table or grant.
3. Establish independently verified exclusion of previously issued provider write capabilities, external and aliased writers, plus positive completion of every admitted write. If any path cannot be proven, retain held state. BYOS with uncontrolled writer access cannot qualify. Verify durable exclusion cannot expire during cleanup.
4. Only then design and integrate the independent authority's narrowly scoped signing service, using the existing challenge and verifier contract. Test concurrent writers, stale or conflicting evidence, restart, loss of connectivity, provider ambiguity, credential isolation, replay and unauthorized signing. Do not implement a permissive issuer from the inventory alone.
5. Complete full application and disposable database verification before activation review. Existing manual CI policy, disabled gates, and current interface remain unchanged.

## Executed verification
Local isolated Node 22.16.0 tests (below declared backend minimum): 9/9 new writer-inventory parser cases, 17/17 existing quiescence verifier cases and 8/8 existing recovery projection parser cases; 34/34 backend passed. Reran 15/15 existing isolated frontend tests. Combined 49/49, zero failures/skips. New parser and test Git blob hashes exactly match the locally tested copies. The SQL candidate was read back and checked for its private invocation, both ledgers, exact latest tuple, sequence bound, freeze hooks, all-off guard and no application-data DML/grants; it was not executed. No new full typecheck, CI, complete checkout, SQL integration, concurrency or provider testing. PostgreSQL and Bun remain unavailable locally, and full frontend lockfile/toolchain verification remains outstanding.

## Release disposition
Stage 8 is partial. This is a canonical ledger inventory foundation only. Durable independent positive completion evidence storage, credential exclusion and the actual independent authority are still unimplemented. No new table, authority, user-facing feature, production request, migration, provider mutation, deployment, merge or activation. User manual unchanged.
