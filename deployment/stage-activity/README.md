# Stage activity

Deploy on top of connected outcomes. A checkpoint ends the current submission on the server-selected route. A later form opens in a new draft only after authorized success. The server controls the entry form, links, role checks and receipt identifiers. Repeat checks remain on new applications. Existing intake windows, pauses, current version and eligibility still apply to subsequent stage drafts. A limited intake reaching capacity pauses the group, so avoid limits on workflows that require a later stage until outstanding visits are complete.

Messages are private to the application. Citizens can see linked groups. Staff must pass current access checks and cannot follow messages into another group. Only the latest submitted visit accepts new messages while open. Corrections append to the same history. Requests use scoped retry keys and the latest revision. The new tables use the existing database ledger.

Apply the stage activity SQL followed by the stage files SQL in one transaction. The latter expects an installation with no previous output rules and retained storage capacity. It enables bounded staff output routes and released document downloads using the existing signed session adapter. Apply `docs/sql/stage-file-access.sql` in one transaction after the storage flags are enabled. It uses the guided release procedure to allow authenticated calls to five signed document entry points. Verify anonymous and direct private calls remain disabled, and that the temporary membership has been removed. Only expressly published delivery policies can produce outputs. The existing owner-approved group destination and verified file-release path are required. Never enable a group as part of deployment.

Apply `docs/sql/group-dashboard.sql` in one transaction after the signed file migration. Run `node --test tests/group-dashboard.test.mjs`. Existing groups keep their allocation. Shared storage uses the existing paid allowance, reservations and destination checks. Keep the database migration during a client rollback so applications pinned to earlier versions can finish. Publish the Worker before enabling the new dashboard on Pages.

Copy the seven verified predecessor modules into a private release directory. Keep the existing secrets, rate limits and compatibility settings. Run from the backend root with Node 24, esbuild 0.25.12 and Miniflare.

```sh
(cd release && sha256sum -c ../deployment/connected-outcomes/SHA256SUMS)
esbuild deployment/group-storage/storage-entry.mjs --platform=node --bundle --format=esm '--external:cloudflare:*' '--external:./annual-base.mjs' '--external:./storage-adapter.mjs' --minify --outfile=release/storage-entry.mjs
esbuild deployment/stage-activity/intake-entry.mjs --bundle --platform=node --format=esm --external:./subscriptions-entry.mjs --outfile=release/intake-entry.mjs
(cd release && sha256sum -c ../deployment/stage-activity/SHA256SUMS)
node deployment/stage-activity/check.mjs release
node --test tests/stage-activity.test.mjs tests/connected-outcomes.test.mjs tests/interactive-runtime.test.ts
```

Verify preflight and signed reads first. Before opening a real service, test a separate owner and applicant, wrong-account denial, required file release, download, a paused destination and continuation. Keep receipts and activity intact during rollback. Pause affected workflows before reverting either application tier.
