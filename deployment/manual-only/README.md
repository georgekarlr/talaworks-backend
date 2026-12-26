# Production API with manual subscriptions

Use this release for TalaWorks. It supersedes the earlier storage and subscription release instructions. Owners save a plan and a Superadmin activates a 12-month term or adjusts its quantities. The API retains status, expiry and capacity checks. Ceintelly purchases use the [integrated TalaWorks adapter](../ceintelly/README.md) and the scoped annual settlement migration in docs/sql. The adapter verifies the owner's saved plan and applies confirmed payments automatically. This API still handles manual subscriptions and never accepts a payment notification directly. The historical retirement script predates Ceintelly collection and must not be reapplied to an upgraded database.

## Verify or reproduce the API

Use a trusted private export of the current six Worker modules, with no settings or secret values. From the repository root run

```sh
node deployment/manual-only/verify.mjs --check ./current
```

To reproduce the transition from the guided group release, supply the matching predecessor modules and a **new** output directory. Only the six names in the current manifest are needed. All inputs present must match the previous manifest. Never commit a production export.

```sh
node deployment/manual-only/verify.mjs ./previous ./clean
node deployment/manual-only/verify.mjs --check ./clean
```

Use subscriptions-entry.mjs as the main module. The historical annual-base name identifies the shared API and authentication implementation. The release removes the provider import, dispatch, named reader, owner wrapper and checkout handler. Review builds in CI are not full production exports.

## Cutover and recovery

1. Confirm there are no online orders, pending notifications, claims, receipts, invoices, settlement work or failed reconciliations. Stop if any need investigation. Stop the dedicated payment schedule.
2. Test the validated module set in isolation. Check authentication discovery, manual admin authorization, storage access controls and rejection of the former checkout and webhook routes.
3. Stage only the verified modules. Preserve the existing nonpayment settings and bindings including sessions, rate limits, managed storage, group setup and subscription administration. Omit payment credentials, webhook configuration, billing service, notification store and checkout switch. Compare before routing traffic.
4. Verify the live export and binding names. Retire the dedicated billing service, empty notification database and monitor connection after checking for other consumers. Drain monitor sessions.
5. The [one-time database migration](../../docs/sql/retire-online-billing-manual-only.sql) was applied transactionally. Do not replay it on a clean or already migrated database. It removes the payment job, monitor login, ingress keys and payment write routines. Empty historical read structures remain for access and quota dependencies. New receipts are rejected.
6. Confirm the manual subscription, saved plan and Superadmin authorization are unchanged. For recovery, redeploy a verified manual-only release with current bindings. Do not restore a pre-retirement Worker version, payment configuration or old SQL setup.

Offline historical fixtures have no production credentials. Changes to a shared merchant account require separate coordination with other products.
