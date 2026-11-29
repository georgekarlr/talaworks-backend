# Backend architecture and implementation plan

## Goals and decisions

Start as a modular monolith. Keep client-side editing in the frontend. The backend becomes authoritative for membership, pricing, permissions, submissions and official document versions. Customer organizations own their permanent file storage. Optional organization nodes own their operational database and exchange only permitted events with the central control plane.

## Before and after

| Before | Target |
|---|---|
| Browser mock services | Versioned authenticated API |
| Local demonstration membership and pricing | Server-derived member counts and versioned prices |
| Browser-local official operations | Authorized transactions with audit records |
| Simulated storage configuration | Customer-owned storage adapters and scoped upload authorization |
| Simulated federation | Policy-filtered asynchronous event exchange |

## Architecture

```text
Frontend (client-side editing)
    | authenticated JSON API
Organization API (shared or customer-owned)
    |-- PostgreSQL / identity / authorization
    |-- storage authorization --> customer-owned object store
    |-- workflow + audit + transactional outbox
    |
    +-- optional federation --> central control plane
                                  licensing + directory + node coordination
```

## Causes and solutions

- Client state cannot enforce access: verify identity and organization membership on every protected request; use RLS as defense in depth.
- Fixed membership packages cause forced upgrades: use versioned base prices and a recurring additional-member rate; derive billable membership from authoritative records, exclude external applicants and pending invites.
- Storage costs grow with documents: authorize direct uploads to customer storage, verify existence, integrity and scan status before issuing official receipts.
- Distributed edits can conflict: one authoritative owner per official record; immutable signed versions; idempotent outbox/inbox events.
- Replication can propagate accidental deletion: independent versioned backups and tested recovery, separate from synchronization.

## Implementation sequence

1. Foundation: health API, pure pricing engine, tests, configuration and documentation.
2. Identity and tenant isolation: choose verified Supabase Auth integration, versioned schema migrations, membership lifecycle, role permissions, negative authorization tests.
3. Subscription and licensing: versioned catalog, membership-derived estimates, immutable historical invoices, contract-based plans; payment provider only after configuration and review.
4. Document metadata and storage adapters: signed short-lived upload authorizations, scoped keys, quarantine and scanning, integrity checks, version immutability, finalize transaction and audit.
5. Forms, submissions, workflow transitions, task assignments, physical custody, public tracking with minimal disclosure, records retention and legal holds.
6. Federation: node identity, policy-filtered outbox, idempotent delivery, conflict resolution, explicit recovery; no unrestricted replication.
7. Deployment: independent configurations, migration/rollback strategy, health/readiness, backup tests, monitoring, security review.
8. Frontend integration: replace mock services incrementally; preserve existing design, routes and client-side editing. Provide clear save, pending and failure states. Update user manuals only for changed behavior.

## UI boundaries

This repository has no frontend UI. Existing frontend design is retained. New APIs should support clear membership cost previews, precise submission receipts, scoped data, and explicit storage/synchronization states. Frontend integration must not present unimplemented endpoints as functional.

## Current status

Only foundation endpoints and a pure price estimator exist. No real plan catalog, identity, database, tenant isolation, billing, storage adapter, federation, CI or deployment is configured. Do not deploy for production records.
