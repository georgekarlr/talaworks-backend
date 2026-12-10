# 13D10L — retained-capacity lifecycle integration (inactive)

2026-12-10. Existing Supabase production database. Migration acknowledged by Supabase; no post-install verification. Predecessor 8636fd485d4b4da5241c8c7742f57f67e1f88c07.

## Goals, decisions and before/after

Before: 13D10K installed unseeded retained capacity policy, attempted-reservation charge fence and inspection-only job definitions; new-file and lifecycle guards still unconditionally required cleanup. After: six existing guard definitions integrate the explicit budget-backed alternative. No policy or budget seeds, feature gates, identity activation, cleanup availability, removal behavior, user-visible UI, or provider operation changed. No user manual change while the feature is unavailable. Existing design adapted rather than introducing a new UI.

## General and specific logic

Preserve canonical registration, exact runtime manifest and physical binding, ordinary actor/revision/domain/reservation and quota checks, existing feature gates and normal cleanup-supported path. Destination readiness requires the existing registered destination plus either original per-mode cleanup prerequisite or the separate retained-capacity readiness predicate for that destination. New file lifecycle, multipart ledger and staff-output transfer alternatives are limited to the existing authenticator / transfer role context; the ordinary reporting predicate is not itself operation authorization. Private manifest binding and lifecycle preflight already enforce machine identity; both require every manifest destination to satisfy retained-mode budget readiness when the separate policy is active. No alternate authorization for arbitrary clients, new raw table access or mutation. Existing cleanup and removal functions untouched. The retained predicate requires administrative policy acknowledgment and budget rows plus all cleanup flags disabled. It does not guarantee headroom or successful admission; the canonical physical quota and global/destination attempt limit checks still enforce actual accounting. No mode is seeded. The retained-capacity path is therefore unavailable.

Exact deployed function signatures, source bodies, owners, modes, search path and ACL pinned in the migration preconditions. Only the private non-login transfer owner receives predicate EXECUTE; temporary installer membership/CREATE revoked before commit. All six existing signatures and grants preserved. Legacy direct runtime preflight remains unchanged (legacy database grants already retired). No separate verification after migration.

## Architecture

```mermaid
flowchart TD
 M[Existing authenticated machine boundary] --> G[Manifest and lifecycle guards]
 R[Unseeded explicit retention policy] --> P[Budget-backed readiness]
 P -. disabled until seeded .-> G
 G --> D[Registered destination and physical binding]
 D --> Q[Canonical physical quota and attempt budgets]
 Q --> A[Canonical storage operations]
 C[Existing removal and cleanup gates] --> X[Disabled destructive cleanup]
 A --> H[Permanent attempted reservation charge fence]
```

## Specific cause and solution

Previous six functions required cleanup availability for file operations even under an explicit bounded retention contract. Add a distinct availability alternative using the existing policy predicate, not a fictitious cleanup worker or caller-set flag. Match existing manifest destination identities and keep the actual quota checks. Legacy cleanup/deletion/release remains denied. Database changes are definitions and one narrow function grant, not feature activation. Source integration is not an operational acceptance or correctness claim.

## Step-by-step continuation

1. Integrate six existing guard definitions (this increment).
2. Resolve restricted Auth hook registration/account provisioning and session visibility, original machine claim handling, exclusive caller permissions and actual operator approval authority. Do not enable machine issuance before the complete serving boundary is enforceable.
3. Establish private durable admission binding, exact destination/budget configuration, physical inventory and old provider credential retirement, backup/restore and resource limits. Obtain explicit operating-mode acknowledgment before seeding retained capacity. Inspection remains evidence-only, not terminal proof; no destructive cleanup.
4. Register Worker and enable frontend capabilities only after enforceable prerequisites; adapt the existing UI and manual to actual retained-capacity limitations (including unavailable removal and indefinite storage charges). Finished-product testing and bug fixes at the requested final checkpoint.

Migration: talaworks_13d10l_inactive_retained_capacity_guard_integration. Exact accepted SQL: docs/sql/hosted-canonical-lifecycle-13d10l.sql. No Google Drive, CI, builds, tests, post-migration verification, credentials, deployment, paid infrastructure or manual update. No operational readiness claim.
