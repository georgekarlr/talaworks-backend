# TalaWorks Backend

Backend foundation for an infrastructure-independent digital workplace.

## Scope

A modular, server-authoritative API for organizational operations. Document editing remains client-side; permanent customer document binaries belong in customer-owned storage. The intended production database and identity layer is PostgreSQL/Supabase, with optional organization-owned deployments.

## Development status

Initial foundation only. No production authentication, billing, storage connections, synchronization or deployment is enabled. Do not use for real organizational records until security and integration testing are complete.

## Design goals

- Tenant isolation and explicit authorization on every protected operation.
- Base subscription plus individually priced additional members, without fixed seat packages.
- Customer-owned file storage and independent backups.
- Optional federation using authorized, versioned events and one authoritative owner per record.
- Composable business logic and versioned API contracts.

No customer data or credentials should be committed to this repository.
