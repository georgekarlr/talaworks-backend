# Private storage access messages

An ineligible user opening file intake previously received a service outage message. When the signed storage scope lookup returns HTTP 403, the Worker now returns the existing access-denied response and stops before reaching a provider. Other failures retain their existing behavior. The scope resolver, eligibility rules, response limits and storage authorization checks are unchanged.

Build from the backend root with esbuild 0.25.12, Miniflare 4.20260730.0 and the previous interactive runtime modules in a private directory.

```sh
node --test tests/storage-scope-status.test.ts
node deployment/storage-scope-status/build.mjs runtime release
node deployment/interactive-runtime/check.mjs release
```

Keep the current entry point, bindings and runtime. Verify the hashes after deployment. An excluded account should see a permission message and no draft controls. Roll back by restoring the previous Worker version. No database or frontend change is needed.
