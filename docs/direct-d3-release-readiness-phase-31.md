# D3 verification automation — phase 31

## Goal and decision
At the user's request, replace the manual-only Backend CI policy with automatic verification on pushes to stage-1. Keep manual dispatch and its optional persistence checkbox. Every stage-1 push runs both existing supported Node matrix entries and the existing six-suite disposable PostgreSQL 16 job. Other branches do not trigger this workflow automatically. Existing cancellation of superseded runs, timeouts, read-only repository permissions, dependency installation, network isolation and PostgreSQL preflight remain unchanged. No production deployment or live database access.

## Before and after
Previously a human had to manually dispatch Backend CI with d3_persistence enabled. Now a push to stage-1 requests both verification jobs automatically; a manual run without the checkbox still runs only the Node matrix. This changes development workflow policy, not the application UI or user manual.

## Architecture
```mermaid
flowchart LR
 P[Push to stage-1] --> N[Node 22.18.0 and 22.x tests]
 P --> D[Six disposable PG16 rehearsals]
 M[Manual dispatch] --> N
 M -->|Optional checkbox| D
 N --> R[Review actual CI results]
 D --> R
 R --> G[Production remains disabled]
```

## Implementation and verification
Add stage-1-only push trigger and allow the persistence job on push or explicitly enabled manual dispatch. Preserve all job steps and the existing runner design. Source assertions confirm the trigger, condition, unchanged Node job, read-only permissions, manual input and exact intended patch. All eleven existing backend capability guards remain false. Actual Actions execution, hosted PostgreSQL tool availability, full integration, rollback and restart tests require observed run results. The change is not a passing CI result. Review the exact commit's Actions jobs and fix actual failures before adding durable canonical publication code. If no push run appears, inspect GitHub Actions permissions/event delivery; manual dispatch remains available. No new SQL, application route, migration, credential, provider operation or deployment.

Release status: NO-GO.
