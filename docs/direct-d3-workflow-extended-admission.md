# Inactive extended workflow admission readiness

## Goals / decisions
Extend owner configuration to sealed advanced conditions, attachment-bearing workflows and version-pinned cross-group routes. Preserve exact applicant eligibility, current destination-owner acceptance and legacy exclusion. Keep all activation constraints; no live group activation or admission. Reuse the current two owner commands and response shape.

## Cause / before and after
The initial owner candidate blocked all advanced/attachment/cross-group configurations categorically. A shared version-readiness helper replaces those blanket checks with feature gates and exact canonical readiness. Existing advanced-admission and visit triggers are refined, and the cross-group operational helper reuses destination-local readiness. Current scalar visit behavior is preserved; cross-group route readiness now also checks target-local attachment requirements. Configuration remains initial-only, paused, explicit and revision-bound.

## Architecture
```mermaid
flowchart LR
 O[Owner readiness / configure] --> V[Sealed version readiness]
 V --> A[Advanced template and route validation]
 V --> B[Exact registered physical attachment binding]
 V --> R[Direct outbound route dependencies]
 R --> D[Current destination owner acceptance and admitted version]
 G[Visit insertion / chosen cross-group route] --> V
```

## Specific logic and implementation
1. Require inactive schema and review constraints, add new extended-admission gate with hard false check. Shared private readiness verifies sealed scope, advanced publication/routes and complete template coverage, guidance gate, attachment field/binding consistency and storage lifecycle gates. Exact enabled verified destination in same org/group; mode-specific fingerprint, runtime registry and physical binding match. All attachment gates including recovery/removal must be reviewed; no provider access or credentials obtained. Database readiness is necessary, not independent evidence of actual worker availability, credential custody, or quiescence.
2. At initial owner configuration, check all direct next-group routes, current destination owner acceptance using existing helper, exact destination admission and sealed version, nonarchived group, first step, eligibility settings and no legacy rules/submissions. Target-local readiness evaluated once per direct edge, no recursive graph traversal beyond depth one; configure downstream groups first. Paused destinations may be configured before activation. Actual route operation still requires active destination and actual applicant eligibility, current acceptance and no repeat. No source access to destination content. Duplicate blocker codes collapsed.
3. Refine advanced-admission insert/update and new visit guard: advanced or attachment-bearing version requires extended/local readiness; new visits require exact admission. Legacy scalar guard unchanged. Cross-group route operational check replaces advanced-target categorical denial with local readiness, retaining roles, condition matching, acceptance, applicant eligibility, no repeat and legacy exclusion. Outgoing dependency readiness is checked at initial configuration, selected destination rechecked at transition; a later change can block that route without rewriting history. Direct scalar fixture admissions remain outside the new owner path. No live switch/update feature.
4. Owner readiness/configure response accepts new sanitized blocker codes. Correct owner audit insert to include group revision, matching existing publication audit pattern. Existing signed operations, routes, ACLs, quotas and private wrapper unchanged: 81 proposed tables, 68 metered, 41 operations, 28 endpoints. No new UI/manual changes.
5. Next: owner version/destination discovery and publication/route acceptance serving, activation interlock and frontend integration with current group controls. Consolidated testing and correction after source completion; actual fencing authority/provider drain and deployment isolation remain blocked.

## Limitations
No tests, CI, builds, migrations, grants, live provider requests, group activation or deployment. SQL/TS dependency, concurrency and actual readiness behavior unverified. All review gates remain disabled. Readiness uses database configuration only, not live provider probes or measured capacity. Existing route acceptance does not guarantee future availability; runtime rechecks required. Initial configuration cannot switch versions; historical records unaffected. No actual advanced or attachment admission claimed.
