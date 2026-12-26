> **Historical release.** Use the [manual-only production instructions](../manual-only/) for deployment and recovery. Older modules and bindings are incompatible with the retired payment infrastructure.

# Manual organization subscriptions

Superadmins can activate one 12-month term for an active organization and change the included staff and storage quantities during that term. Changes keep the original expiry. The role covers subscription administration only and does not give access to submissions, files or role management. External payment handling remains outside TalaWorks. No PayMongo checkout, charge, invoice or receipt is produced.

## Administration

A database administrator assigns or disables individual verified principals in the private subscription administrator registry. Do not seed the role from an organization owner flag, browser input or a login email. Verify the intended principal before granting this platform-wide role. The public RPC takes only the command. The database obtains the actor from the existing validated session and checks the live registry on every call. Access to the registry and immutable subscription history remains private.

Select **Settings & Billing → Superadmin**. Search by name or complete organization ID. Check the ID before activating. The initial quantities come from the saved review when available. The owner is separate from staff seats. Each plan includes 1 GB of database and 1 GB of file capacity before extras. The role can activate its own organization. No payment information is entered.

Select **Activate subscription** once. During a manual term use **Save configuration** to change the quantities. Refresh after an uncertain result and inspect the status and expiration before another command. The committed history stores the actor, target, request ID, prior version, action, limits and dates. A repeated request cannot start a second term. Changes to an enforced database allocation require separate quota review. File capacity cannot drop below the total allocated to managed destinations.

Online claims, outstanding invoices and live storage extensions block activation. Active manual terms block online checkout and invoice creation for the same organization. After expiry the owner can start another term. Manual terms flow through the organization access, seats and storage projections without changing the online receipt ledger. Storage deployment and verification remain independent.

## Release verification

Apply [the database migration](../../docs/sql/superadmin-subscriptions.sql) once in a transaction. It grants no Superadmin roles. Run the isolated checks from the backend root.

```sh
node --test tests/superadmin-subscriptions.test.ts tests/subscription-handler.test.ts
esbuild deployment/subscriptions/subscription-handler.mjs --bundle --format=esm --platform=browser --outfile=subscription-handler.mjs
```

Version 42 uses esbuild 0.25.12 for the handler. Keep all seven [version 40 modules](../private-storage/SHA256SUMS) unchanged. Add the bundled handler and the subscriptions entry module as the main module. Preserve the existing named exports, compatibility settings and bindings. The only added binding is TALAWORKS_SUBSCRIPTION_ADMIN_REVIEWED set to true. Verify the deployed modules against both checksum lists. Version 43 replaces the embedded session handler as described in the [session release](../session/README.md). Use the frontend subscription admin browser test to check the settings flow with intercepted requests.

To suspend administrative changes, disable the affected admin registry entries or revoke authenticated execution on both the public and identity subscription admin functions. Disabling the Worker alone does not revoke database permissions. If needed, use the verified manual-only release. Keep the subscription records and capacity projections intact to preserve active access and support reconciliation.
