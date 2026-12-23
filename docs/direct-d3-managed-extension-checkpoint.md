# D3 extended managed checkpoint — 13D10B–G

## Verified baseline
Manual [CI 49019373580](https://github.com/georgekarlr/talaworks-backend/actions/runs/49019373580) at 3bce8eaa17ecfc4485a838aa917730eae99e083e passed all three jobs: 494/494 Node tests on each of Node 22.18.0 and 22.x, 51 Python harness tests, actual PG17 role experiment, 64 source pins, all 64 managed foundation steps, settings grant/probe/revoke and scratch shutdown. This proves the fixed disposable prefix through 13D10A only.

## Goal and decision / before and after
Before: the actual managed-role review stopped after the read-only role probe at step 64. After: retain the same independently runnable baseline and add an opt-in fixed extension in the same scratch-cluster execution. B–G use existing exact historical SQL pins, external transaction boundaries and the non-superuser installer. Do not extend the temporary settings grant, alter historical SQL, add hosted permissions, seed budget rows, register accounts, enable capabilities or change the user-facing UI. Keep the inventory of 123 sources non-executable.

## General and specific logic
- Validate and snapshot the original 64 sources and the six extension files before opening a cluster. Reject missing pins, mismatched bytes, duplicate paths, altered transaction boundaries or a combined byte budget excess.
- Run the original permission brackets only at steps 29, 37 and 64. Revoke settings access before B starts; stop on failure of the grant, probe or revoke.
- Run B (guard/hook), C (issuer), D (session boundary), E (operation binding), F (domain RPCs), G (inactive canonical ledger foundation) in exactly that order, as postgres with one external transaction per file.
- Trust each historical migration's own assertions, not a claim of full hosted parity. A migration failure stops the extension and disposes of the cluster. Never fix a failure by weakening role predicates or expanding live access.
- The manual backend CI job first runs the unchanged baseline and then a separate fresh-cluster extended run. This duplicates prefix execution deliberately to retain independently identifiable baseline evidence.

```mermaid
flowchart TD
  A[Pin and snapshot 64 plus 6 files] --> B[Disposable managed prefix]
  B --> C[Final probe and settings revoke]
  C --> D[B guard and hook]
  D --> E[C issuer]
  E --> F[D session boundary]
  F --> G[E operation bindings]
  G --> H[F domain RPCs]
  H --> I[G empty ledger foundation]
  I --> J[Stop scratch server and report scoped result]
```

## Implementation and verification sequence
1. Reuse the original runner and its external transaction registry; add fixed `--extended` mode for preflight and execution.
2. Add eight synthetic regression cases covering exact prefix/order/role, changed bytes, missing external pin, wrong wrapping, revocation failure, total byte limit, successful ordering and first extension failure. Expected Python count: 59. These additions have not yet run.
3. Dispatch Backend CI on d3-recovery-operator-discovery. Check original 64/64, then 70/70 extension and both shutdowns. If it fails, inspect the first actual native SQL error and preserve the baseline.
4. Only after G succeeds, evaluate H–L, later dependency ordering, actual ledger behavior, ACL and concurrency. Durable authority, real writer exclusion and full integration remain outstanding.

No user-facing logic, manual, activation flags, live database or provider changes. No frontend redesign. This is Stage 8 partial verification, not release authorization.
