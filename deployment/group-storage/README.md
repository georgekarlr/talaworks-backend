# Guided group storage

The storage entry extends the existing private owner deployment. Retain the other modules, rate limiter bindings, environment, bucket pin and encrypted secrets. Compare the full deployed module set with SHA256SUMS. Build from the repository root with esbuild 0.25.12.

```sh
node --test tests/guided-group-storage.test.mjs
esbuild deployment/group-storage/storage-entry.mjs --platform=node --bundle --format=esm '--external:cloudflare:*' '--external:./worker.mjs' '--external:./storage-adapter.mjs' --minify --outfile=dist/storage-entry.mjs
```

Apply docs/sql/guided-group-storage.sql to the existing private owner schema within a transaction. Apply guided-group-quota-guard.sql after it to isolate operator checks from API session validation. Use separate random proof and intent secrets for the storage protocol with matching private database keys. Never include values in source or deployment logs. The one-time guided-group-release.sql migration requires a clean installation with no group assignments. It enables authenticated signed operations and held capacity accounting. Interrupted reservations can continue to count against available space. Staff transfer, multipart, external storage and automated cleanup remain off.

Deploy the storage entry with TALAWORKS_GROUP_STORAGE_RELEASE set to guided-v1. Check scripts/managed-upload-readiness.sql and test the Space step as an owner. The initial check tests a 1 MB allocation inside a rolled back subtransaction. Confirmation repeats storage checks with the requested amount and saves the plan atomically. Publishing rules and opening intake remain independent owner actions.

For rollback, pause any opened groups and restore the previous Worker version and Pages build. Preserve existing bindings, signed keys, reservations and file records for reconciliation. Verify transfer access is closed before changing grants or gates. Never rerun the initial release migration to recover an existing allocation.
