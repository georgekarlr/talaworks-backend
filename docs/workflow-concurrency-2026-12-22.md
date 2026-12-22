# PostgreSQL concurrency review

22 December 2026 · [Backend baseline](https://github.com/georgekarlr/talaworks-backend/commit/19684c02006c7c9ef7fafb69a62c29949eca6805) · [Previous checks](worker-billing-isolation-2026-12-22.md)

The [erasure rehearsal](../tests/sql/workflow-erasure-rehearsal.sql) previously tested rollback and repeated calls in one session. The [new fixture](../tests/sql/workflow-erasure-race-fixture.sql) keeps the original review ID while two sessions compete in a disposable clone. The [runner](../scripts/disposable-workflow-admission-concurrency.sh) waits for PostgreSQL to identify the first session as a blocker before it commits. A missing lock wait fails the test.

| First transaction | Waiting transaction | Observed result |
| --- | --- | --- |
| Owner places a hold | Erase using the earlier review | Erasure denied. Answers and verified inventory survived. Releasing the hold did not revive the old review. |
| External review reports a hold | Erase using the earlier review | Erasure denied. No receipt or erasure audit event appeared. |
| Owner erases after fresh clearance | Repeat the same request | Both sessions returned identical receipts. One receipt and one audit event persisted. The receiving decision and application survived, and storage charges stayed at zero. |

The applicant and a group manager could not replay the owner's receipt. A mismatched review ID also failed. All erasure operations used synthetic records with simulated file absence. No application, migration, role grant or hosted setting changed.

## Local results

Two independent runs on PostgreSQL 16.16 each observed 32 lock waits with the expected outcomes. These covered six multipart operations, eight reservation and shared capacity cases, four admission and decision cases, six sharing cases, two frozen cleanup cases, three erasure cases and three upload cases.

This workspace disallowed Unix sockets. A temporary runner used password-authenticated IPv4 loopback and a new disposable cluster for each run. It ran 110 of the 111 ordered inputs. The core pilot authorization regression requires an empty listen address, so it ran separately with its prerequisites in single-user mode. Both the pilot journey and removed-session denial passed. The repository runner still requires a private socket.

## Reproduce on a PostgreSQL 16 host

Run as an unprivileged user with the PostgreSQL 16 tools on PATH. The first command checks delimiters. The second initializes and removes a private test cluster.

```sh
bash scripts/test-disposable-postgres.sh --check-only
bash scripts/test-disposable-postgres.sh
```

The normal socket run, additional pilot quota and TLS suites, protected hosted journeys, deployment migration replay and physical storage verification remain separate checks. No live deletion or release is authorized by this review.
