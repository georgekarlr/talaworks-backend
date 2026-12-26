# Staff stage permissions

Apply the stage permissions migration in one transaction after document edits. The patch verifies each predecessor before committing. The initial empty restriction table preserves current grants. A group owner can narrow one member’s access to a published stage across revisions. A shared receipt uses the lowest permission on its actual form path. Assignment never grants access.

1. Run `node --test tests/stage-permissions.test.mjs tests/stage-activity.test.mjs tests/group-dashboard.test.mjs tests/document-edits.test.ts`. Check no access, read only, inherited access and an applicant’s own history with isolated identities.
2. Keep the private release directory for the existing Worker including the outer document edit handler. Rebuild only the intake core using `esbuild deployment/stage-activity/intake-entry.mjs --bundle --platform=node --format=esm --external:./subscriptions-entry.mjs --outfile=release/intake-core.mjs`.
3. Compare against the current deployment. Retain all other modules, bindings, handlers, compatibility flags and storage configuration. Run `node deployment/stage-activity/check.mjs release`. Promote the version on the existing Worker before releasing the web interface.
4. Verify the group dashboard, permitted receipt navigation, messages and document controls. Use a separate test group for changes to access. If the web client or Worker must revert, retain the database restrictions and audit records.
