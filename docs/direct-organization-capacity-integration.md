# Organization capacity integration — direct stage-1 development

## Goals and decision
Consolidate the read-only organization capacity contract with the frontend main commit ee34dd21692b5c284083d25c1f4b8e5f845441f3. Reuse the existing authenticated organization-detail RPC and owner-only card. No new endpoint, payment action, grants, entitlement changes, deployment or database execution.

## Before / after
Before: the backend returned the organization envelope without validating optional capacity data. The quota candidate depended on a newer schema and its read-only projection was embedded in a larger settlement SQL source. After: the existing HTTP route validates an optional capacity record against the selected organization and active owner, exact measurement/version/fields, consistent bounded integer quantities and confirmed allowance or explicitly unprovisioned state. Missing capacity preserves the existing envelope. An invalid supplied capacity fails closed. The original quota SQL is retained in docs/sql as a dependency-gated source candidate; a separate read-only SQL upgrade connects the private projection to existing C2 organization detail without expanding public grants.

## Architecture
Frontend owner capacity card -> existing organization detail API -> authorized C2 RPC -> organization projection + optional private capacity record -> strict response validation. Existing storage, identity, membership and billing paths otherwise unchanged. No synthetic capacity, new UI or inferred entitlement.

## Implementation sequence
1. Consolidate pure capacity arithmetic, original quota source, and strict HTTP projection (this commit).
2. Consolidate the schema dependencies of the quota source in order; review actual installed schema and current org_detail definition before any database changes. Its strict preflight intentionally rejects mismatched schemas. The original quota source must be applied as a single transaction only at the approved integration point; no source execution is performed here.
3. Review the standalone organization-detail upgrade against the actual C2 definition; preserve its existing authorization and grants. The source requires the private owner projection and quota table; no automatic execution, grant or subscription provisioning. Reconcile the original draft settlement projection to avoid duplicate or incompatible function replacement in later consolidation.
4. Complete remaining application integration, then perform consolidated testing and correction. No intermediate CI or local environment required.

## UI and manual
Frontend main already contains the conditional owner-only card and corresponding user guide. No additional user-facing behavior or manual edit in this backend increment. No new commercial terms advertised.

## Limitations
The full draft is not merged wholesale. Actual metering and data availability depend on schema consolidation and database integration. The source has not been built, tested, deployed, or executed against a database. Existing production behavior remains subject to actual deployment and configuration.
