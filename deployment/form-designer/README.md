# Paused group design drafts

The first interactive designer saves one versioned working copy for a paused group. A group Owner or Manager may read and replace it. The server checks the session, group revision and independent draft revision. Only design metadata belongs in this endpoint. Sample answers and file counts stay in the preview. The draft has no publishing authority. Existing form rules, intake policies and application data are unaffected.

Apply [the additive migration](../../docs/sql/group-form-designer.sql) once in a transaction. Run the tests below. Start with the verified six manual-only modules and build the updated intake entry using esbuild 0.25.12. The prior intake entry is replaced. Verify the exact seven module hashes and keep existing bindings.

```sh
node --test tests/form-design.test.ts tests/intake-policy*.test.ts
node deployment/manual-only/verify.mjs --check ./release
esbuild deployment/form-designer/intake-entry.mjs --bundle --platform=node --format=esm --external:./subscriptions-entry.mjs --outfile=release/intake-entry.mjs
(cd release && sha256sum -c ../deployment/form-designer/SHA256SUMS)
```

Deploy the Worker before Pages. Recovery can revert Pages and restore the previous intake entry without deleting drafts. A later publishing release must independently validate every block, choice, condition, target and storage requirement before admitting applications. Never execute a saved draft as a published definition.
