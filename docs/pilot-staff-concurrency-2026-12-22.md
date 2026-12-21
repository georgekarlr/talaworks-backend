# Staff authorization and concurrent database checks

22 December 2026 · Manila · [Parent review](worker-billing-isolation-2026-12-22.md)

**Local checks passed. Release remains on hold.** The change affects disposable tests only. No application behavior, production grants or migrations changed.

## What happens when an approver loses access

The pilot runner creates a separate database from the clean core checkpoint. Four synthetic accounts exercise the public functions as the organization owner, applicant, unrelated organization owner and assigned staff member. The staff member can begin review as a Processor. A Processor cannot approve, and an applicant with the Approver role cannot approve their own submission. The owner then removes the applicant's staff role and promotes the independent staff member to Approver.

Two PostgreSQL sessions compete on the same case. The runner waits for PostgreSQL to identify the first session as the blocker before it commits. A timeout or missing lock fails the test.

| First transaction | Waiting operation | Verified result |
| --- | --- | --- |
| Owner removes the staff role | Staff member approves | PostgreSQL denies the approval with SQLSTATE 42501. The revision and review state stay unchanged. No approval event or approval audit row appears. |
| Staff member approves after the owner restores access | Owner removes the role | One revision increment, one approval event and one audit record identify the approver. The former approver loses inbox, detail and close access. The applicant can see the approved decision through personal history. |

The ordinary pilot transaction still rolls back. Only the dedicated clone commits the test rows, and the runner drops the clone before the quota tests. Two negative controls on temporary copies confirmed that an incorrect expected error and an attempt to commit race data in the ordinary database both fail.

## Verification

The combined run passed 45 distinct cases with observed lock waits. The TLS run repeats the 29 base scenarios, which count only once.

| Coverage | Distinct cases |
| --- | ---: |
| Multipart, workflow reservations, sharing, holds and cleanup | 29 |
| Additional restricted attachment and output operations | 5 |
| Role revocation and approval | 2 |
| Quota accounting, concurrent drafts, retries and term expiry | 4 |
| Simulated billing admission, replay, expiry, rotation and timeout | 5 |

Backend type checking and all 909 Node tests passed. The restricted Node database adapter passed TLS, certificate rejection, role and actor reset, retry and synthetic cleanup checks. The pilot also exercised selected hosted function definitions against local fixtures. No live QR Ph payment or storage operation took place.

## Reproducing the checks

Use an unprivileged account with PostgreSQL 16 and pgcrypto, Python 3, OpenSSL, Node 22.18 or newer and the locked dependencies. Put the PostgreSQL tools on PATH.

```sh
npm ci --ignore-scripts
npm run typecheck
npm test
bash scripts/test-disposable-postgres.sh --check-only
bash scripts/test-disposable-postgres.sh
bash scripts/test-disposable-postgres.sh --pilot
bash scripts/test-disposable-postgres.sh --tls-node
bash scripts/test-billing-provider-admission.sh
```

The core fixture requires an empty listen_addresses setting. The runner used to enable a loopback listener before this fixture in TLS mode. It now completes the socket-only sequence first and restarts the same disposable cluster with TLS for the restricted clients.

**Environment limitation.** This workspace disallows Unix sockets. Temporary copies used PostgreSQL 16.16 on authenticated IPv4 loopback with generated credentials. The local guards checked the newly created data directory and loopback endpoints. The temporary transport and path changes are excluded from the review branch. The restart, lock waits and application checks ran locally. The original Unix-socket transport still needs verification on a compatible host.

## Release decision

Keep the release on hold pending the native runner check, protected staff, applicant and unrelated-account journeys in an authorized environment, migration and rollback rehearsal against a deployment snapshot, and separate approval to release. Live payment delivery and physical storage transfers remain unverified and outside this simulation.
