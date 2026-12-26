> **Historical release.** Use the [manual-only production instructions](../manual-only/) for deployment and recovery. Older modules and bindings are incompatible with the retired payment infrastructure.

# Private file handling in the production API

On 23 December 2026, Worker version 40 added the user-session storage adapter to version 39. The five original modules, including the payment notification handler and annual reader, are unchanged. The new entry point preserves both named exports. The existing bindings are retained with one additional binding, TALAWORKS_STORAGE_RATE_LIMITER, set to 20 requests per 60 seconds in namespace 2026122302.

**File transfers remain disabled in this release.** The API continues to use its existing behavior until the [storage checks](../../src/workers/canonical-serving-bindings.ts) and [release conditions](../../src/workers/user-storage-worker.ts) pass. A successful deployment or a healthy authentication endpoint alone says nothing about bucket access.

## Reproduce version 40

Use the adapter sources at commit 9aa5833cd51bebd33de85b19a307da091003ff7c or this documentation commit. Start in the backend root with the locked dependencies installed. Set BASE to an absolute directory with the five original version 39 modules from the authorized Worker export. Keep the export outside the repository. Run the following in a shell with esbuild 0.25.12 available.

```sh
set -eu
test "$(esbuild --version)" = "0.25.12"
out=$(mktemp -d)
for module in worker annual-base annual-reader owner-edge paymongo-webhook
do
  cp "${BASE:?}/$module.mjs" "$out/"
done
cp deployment/private-storage/storage-entry.mjs "$out/"
esbuild src/workers/user-storage-worker.ts --bundle --platform=node --format=esm \
  '--external:cloudflare:*' --minify --outfile="$out/storage-adapter.mjs"
manifest="$PWD/deployment/private-storage/SHA256SUMS"
(cd "$out" && sha256sum -c "$manifest")
```

The checksum list covers all seven live modules. This procedure only builds and checks files. A mismatch means the artifact differs from version 40. Review any new base and its service bindings before composing another release.

## Activation and recovery

- Verify an eligible active group, its file allocation and its assigned destination. Restrict transfer credentials to the private bucket and the assigned prefix. Keep cleanup credentials outside the serving Worker.
- Verify destination fingerprints, distinct proof and intent keys, database permissions and the review settings before enabling the release. Keep secrets in the production secret stores.
- Test access with synthetic records, including a denied cross-account read and a verified round trip. Check capability discovery and the payment and authentication paths separately. The local provider simulation cannot verify production credentials.
- If the entry point causes a regression before activation, restore the previous Worker version and verify its bindings, authentication and payment routes. After activation, first disable transfers and reconcile outstanding reservations before changing destinations or credentials.
