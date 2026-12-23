# 13D10F — inactive canonical domain RPCs and adapter integration

2026-12-10. Predecessor 1227262db5991d2f1cee4579d091815b905e1157. Existing production database; Supabase acknowledged migration successful. No post-migration verification.

## Goals, decisions and before/after

Before: private machine guard and bindings installed but no hosted operation RPCs; legacy-only canonical runtime guards. After: 12 retained reservation/read/domain RPCs (12 private owner-controlled definers and 12 public invokers), exact transfer-owner canonical dependency grants and three existing canonical runtime adapters with new gated machine branch. All public and private operation RPC execution withheld from external machine roles, no authenticator membership or registry subjects. Machine guards remain hard-denied. No obsolete claim/record/commit, legacy multipart or cleanup RPCs installed. No cleanup adapter change or destructive release. Existing UI/filename privacy, ordinary Auth, feature gates and API-only production Worker unchanged. No user manual update.

## General and specific logic

Use exact retained Worker contracts: reserve, read_target, file_control, file_open, file_form, file_create, file_command, output_reserve, released_output_page, released_output_target, staff_output_page, staff_output_command. Live catalog discovery confirmed actual 12 canonical service signatures, postgres ownership, security mode and legacy ACL. Grant only those exact functions to restricted NOLOGIN owner. Each private wrapper authenticates original machine; saves original singular/plural/sub, runtime manifest and machine context; saves exact effective gateway claims (singular precedence), binds physical destination manifest then ordinary actor/session; executes fixed canonical service and restores all five GUCs on success. Statement/subtransaction failure rolls back context. No generic SQL or caller-selectable function. Existing canonical actor, reservation, staff and lifecycle predicates remain required. Public invokers are not operational grants. Role creation permissions and new RPC ACLs checked atomically, temporary SET/schema CREATE restored. Existing canonical owner receives only exact private lifecycle preflight EXECUTE; private preflight independently requires authenticated machine claims and manifest scope.

Adapt the actual three canonical runtime guards: attachment_runtime_preflight, require_released_output_runtime, require_staff_output_runtime. Pin actual prior body (outer whitespace trimmed), owner, stability, ACL; preserve legacy branch and original gates; HTTP branch requires exact authenticator/machine role and private preflight. Preserve canonical adapter ACLs, no cleanup adapter integration. A future v2 activation must address existing lifecycle and destination predicates that require cleanup availability; cannot falsely advertise a cleanup worker or enable destructive cleanup without independent terminal proof. Legacy functions still have existing grants; disabled legacy login is not proof of provider key retirement. Existing lifecycle guards and scoped reads require full reconciliation with v2 before activation. No assertion of actual operation success or completed permission review.

## Architecture

```mermaid
flowchart TD
 R[Public invokers - execution denied] --> P[Private restricted transfer owner]
 P --> G[Original machine and exact context]
 G --> B[Manifest and ordinary live actor]
 B --> C[Fixed canonical service]
 C --> L[Canonical runtime guards]
 L --> M[Private lifecycle preflight]
 M --> G
 C --> S[Existing domain predicates and data]
```

## Cause and solution

Missing operation entrypoints and legacy-only runtime guard prevent hosted domain operations. Install only required retained entrypoints, fix complete JWT context restoration, and integrate narrow machine branch without activating legacy mutation surfaces or weakening canonical checks.

## Step-by-step

1. Install retained domain RPCs and three gated adapters (this increment).
2. Reconcile consolidated canonical v2 attempt/dispatch/registry and receipt migration with actual roles, existing functions and scoped policies; fix immutable slot/operation intent binding and all wrapper restoration paths; preserve inactive machine guard and ungranted public RPCs. Old 13D9J draft cannot be executed as-is.
3. Resolve cleanup availability semantics with explicitly bounded retained capacity and no unsupported destructive evidence; actual machine account/hook, legacy credentials, resource/restore requirements, durable admission and destination budgets remain open.
4. Activate only when enforceable, then finished-product testing and bug fixes as requested.

Migration: `talaworks_13d10f_inactive_domain_rpcs_and_adapters`. Exact accepted SQL: [sql/hosted-machine-domain-rpcs-13d10f.sql](sql/hosted-machine-domain-rpcs-13d10f.sql). No Google Drive, CI, tests, builds, post-migration verification, credentials, new infrastructure or Worker deployment. No business data or feature gate changes. Operational readiness not established.
