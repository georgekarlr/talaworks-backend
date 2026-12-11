# Closed D3 owner discovery, publication and activation interlock

## Goals and decisions
Expose bounded owner-only version/destination/incoming-route metadata, sealed publication and explicit destination-owner acceptance through the existing isolated metadata serving path. Preserve current SQL validators, exact revision/idempotency keys and no automatic activation. Use a separate hard-false activation interlock at the groups status boundary. No provider access, new grant, new table or live change.

## Cause / before and after
Owner configuration previously required known version/destination IDs and publication/acceptance had private SQL only. New pages expose sealed version summaries, destination binding readiness and exact incoming routes scoped to a supplied source version. Commands reuse existing nine-argument publication and route acceptance. Existing group status updates cannot activate a group with a sealed workflow/admission without explicit readiness and a separately reviewed gate.

## Architecture
```mermaid
flowchart LR
 O[Current group owner] --> D[Bounded metadata pages]
 O --> P[Explicit publication / route acceptance]
 P --> V[Existing canonical validators and immutable records]
 D --> A[Owner admission readiness / configuration]
 A --> G[Existing group status change]
 G --> I[Activation interlock: hard off]
```

## Implementation and specific logic
1. Inactive prerequisite, two new constrained-false flags owner serving and group activation. Owner scope checked via existing organization/group lock, owner ID and Owner role, authenticated signed context. Pages 1..10, exclusive ascending cursor; versions include entry step, destination ID and configured flag; destinations include only ID, mode, binding readiness (not secrets/fingerprint); incoming routes scoped to known source group/version and exact owned destination, no foreign form/content. Incoming source discovery and full version detail remain pending.
2. Publication uses explicit confirmation, exact revision/key, definition, guidance, conditions, nullable destination, existing SQL canonical validation, sealed publication receipt. Route acceptance requires current target owner and exact source version/step/route, revision and confirmation. Existing idempotency and ownership-change policy retained. Publication body <=12 KiB, SQL JSON <=15,000 bytes and existing signed envelope <=16 KiB remain; larger definitions supported by SQL alone are not supported by this serving candidate. No expansion of shared transport cap.
3. Five signed operations ownerVersions, ownerDestinations, ownerIncomingRoutes, ownerPublish, ownerAcceptRoute; five POST endpoints under existing inspection prefix /owner/versions/page, /owner/destinations/page, /owner/routes/incoming, /owner/publish, /owner/routes/accept. Fixed payload and result contracts, no provider lanes or credential loaders; other command body bounds unchanged. Page/receipt response <=4 KiB. 81 proposed tables, 68 metered, 46 signed operations and 33 endpoint candidates.
4. Group activation BEFORE UPDATE OF status guard checks sealed workflow/admission presence, separate hard-off gate, exact configured version, shared extended readiness, eligibility, legacy exclusion and entry step. No group status mutation in new owner commands. Legacy-only groups without sealed workflow/admission unchanged. Groups with both legacy intake and sealed D3 version deliberately blocked from new activation; do not silently migrate. Already active groups not retroactively paused. Existing lock and concurrency behavior requires consolidated review.
5. Next: source/target route discovery without prior IDs, full version detail and large-definition bounded transport, applicant/staff lifecycle serving and frontend owner integration. Actual distributed fencing authority remains external deployment blocker. Consolidated testing after source completion.

## UI and limitations
Reuse existing group control design later, no UI/manual change or original filenames. No tests, CI, builds, migrations, grants, credentials, provider calls, deployment or activation. Source only, hard-off gates and revoked wrapper unchanged. SQL/TS compatibility, response sizes, exact role/lock behavior and activation interlock require verification. Binding readiness is database metadata, not live provider availability. No claim of operational serving or activation.
