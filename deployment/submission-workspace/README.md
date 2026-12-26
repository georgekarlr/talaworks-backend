# Submissions and task management

1. Install after stage permissions. Run the submission workspace, group dashboard, stage access and stage activity tests against synthetic records. Confirm receipt scope, eligibility, handoff reasons and stale claims.
2. Apply the submission workspace SQL as one transaction. The queue reads from the dashboard RPC. Each submitted receipt stays pinned to the published version. No task, role, title or timer is set during installation. A prior client must refresh before it can send a new assignment with the case revision.
3. Build from the backend root with `esbuild deployment/stage-activity/intake-entry.mjs --bundle --platform=node --format=esm --external:./subscriptions-entry.mjs --outfile=release/intake-core.mjs` in a private copy of the current release. Keep the existing outer document handler, remaining modules, flags, secrets, schedules, routes and rate limits. Run `node deployment/stage-activity/check.mjs release`.
4. Promote only the reviewed core change on the existing Worker and then release the web client. Verify an authenticated read of the list, board, settings and assignment dialog without changing a live assignment. Retain the tables and permissions on rollback.

## Behavior

Queries filter before pagination. Only a group owner can select a short text title for the current version. Earlier stage answers never supply a later receipt’s title. Workload counts include received and in-review tasks, including correction requests. Assignment history retains handoffs and the task dialog shows the latest 30 changes to eligible processing staff. A takeover always requires a new confirmed assignment. Staff may hand off tasks they hold. Managers and owners may reassign immediately within their stage access. An assignment cannot grant approval rights.
