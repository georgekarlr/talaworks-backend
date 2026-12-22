# Protected case handling across HTTP and PostgreSQL

22 December 2026 · Manila · [Database recovery rehearsal](pilot-database-restore-2026-12-22.md)

The local pilot now sends requests through the Node HTTP server and application gateway to public PostgreSQL functions. It uses the approved case created by the staff race tests. A separate database clone isolates changes from the backup and quota checks.

## What the rehearsal verifies

| Request | Required result |
| --- | --- |
| No session | HTTP 401 with a sign-in error |
| Applicant opens their receipt and history | Original receipt and approved decision |
| Unrelated account opens the receipt or staff case | HTTP 403 |
| Owner requests someone else's personal submission | HTTP 403 |
| Applicant tries to close their case as staff | HTTP 403 |
| Owner assigns the Approver role | Staff inbox contains one case with the close action |
| Owner removes the role while the same staff token remains in use | Empty inbox, then HTTP 403 for details and closure |
| Owner closes with a stale revision | HTTP 409 requesting a refresh |
| Owner closes with the current revision | Applicant sees closure and keeps the original receipt |
| Database session removed while the simulated provider still accepts the token | HTTP 403 for the session, submission and history. The owner retains access. |

Every checked response must disallow caching. Denials must contain exactly the expected public error. The simulated provider recognizes four synthetic tokens. A fixed list of procedures and parameter names maps gateway calls to database queries with bound values. Each call sets the authenticated role and the account claims inside its own transaction.

## Reproduce on an isolated Linux host

Use Node 22.18 or newer and PostgreSQL 16 with pgcrypto and the archive utilities. Use an unprivileged account. The HTTP runner requires the locked dependencies. The existing SQL-only pilot can still run without Node.

```sh
npm ci --ignore-scripts --omit=dev --no-audit --no-fund
bash scripts/test-disposable-postgres-prerequisites.sh
bash scripts/test-disposable-postgres.sh --pilot-http
bash scripts/test-disposable-d3-persistence.sh
```

The HTTP exercise passed locally using an authenticated loopback adaptation. The checked-in database connection requires a private Unix socket. Check the exact commit's Backend CI and Workers compatibility review results for native verification. The persistence job covers writer fencing, dual journals, credential lifecycle, admission attempts, dispatch handoff and global checkpoints.

## Limits

The identity provider and PostgREST transport are simulated. Account authorization and case state run in PostgreSQL. The fixture owner represents an organization administrator. This test does not exercise a payer, live sign-in, hosted routing, browser accessibility or a deployment snapshot. QR Ph and storage remain simulated. Hosted acceptance still requires a designated environment and dedicated test accounts. No deployment or capability change is part of this review.
