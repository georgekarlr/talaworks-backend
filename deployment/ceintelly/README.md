# TalaWorks collection integration

**Planned** · [Independent organization terms](SUBSCRIPTION_PLAN.md) covers multi-year renewals, per-unit grants, delegated billing and protection. Follow the current operating procedure below until release.

Use the existing talaworks-b2-dev Worker. Keep the registered API domain. Package the checkout, activation, profile and Worker entry modules beside the verified seven stage-activity modules and select worker.mjs as the main module. Preserve all original settings, named exports, secrets and rate limits. Route talaworks.ceintelly.com/ceintelly-qrph to this same Worker. The original API handler receives owner and quote lookups in process.

Bind CEINTELLY_ORDERS to TalaOrders on ceintelly-paymongo-webhook. Use the existing TalaWorks project publishable key. Keep TW_TOKEN in Worker secrets and only its SHA-256 verifier in the local collection schema. This credential authorizes the scoped settlement procedure and never leaves TalaWorks. Retain the schedule `1-59/2 * * * *` for payment delivery. Keep hosted issuance disabled until all account, invoicing and price checks are approved.

The existing activation transaction binds the package to the purchaser and organization before releasing the checkout ticket. Commit a matching receipt and local entitlement before acknowledgement. When draining, keep the binding, credential and schedule active. Preserve manual subscriptions, seat checks and quotas.

## Owner and organization checks

Apply the annual collection schema followed by the identity migration before deploying the owner-bound handler. Only use the verified active owner principal and organization returned by the existing API. Each saved quote revision uses a stable request key. Reopening a cancelled quote requires a new saved quote. The local settlement transaction checks the account, organization, key, order, payment, intent, price and package before returning a previous receipt or recording a new one. On an identity conflict leave the order unacknowledged for review.

## Organization billing profiles

Apply the billing profile migration after the annual and identity migrations. The private collection credential gates the billing RPC and the organization API and database both verify the active owner. Only owner-originated billingRead and billingSave actions can access the profile. Creation requires revision zero. Updates compare the last saved revision. A conflict requires a reload.

Enable BILLING_PROFILES=yes after the merchant Worker supports openWithBilling. Checkout sends a revision and reads the stored values server-side. A different profile revision cannot change a previously opened order. Preserve the existing collection schedule, origin, API handler and settlement procedure. Set the flag to no to pause profile reads and new snapshots while keeping the database and payment recovery in place.

## Phase 20.6E · Workspace billing notices

The read-only team operation `alerts` verifies the active session and expected principal, then reads the same actor-wide inbox as `mine`. The zero organization ID denotes the inbox. The response contains the actor, invitation count and grouped notices. It carries no approval, entitlement or checkout authority. The existing team board still verifies permissions for every action.

Deploy the Worker before the client. Preserve the deployed intake and mail modules, bindings, compatibility flags, routing and schedules. Run `node --test deployment/ceintelly/*.test.mjs` from the repository root with mocked integrations. Check 401/403 for lost access, 429 for throttling, 503 for an invalid summary or temporarily failed read, and a successful zero count for a verified empty inbox. Roll back the client before the Worker if compatibility fails.
