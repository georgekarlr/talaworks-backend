# Applicant document edits

Apply the document edits SQL in one migration after the group dashboard. Use the existing managed bucket, proof key and storage rate limiter. Leave legacy cleanup turned off. Transfer verification and discovery still run through the signed user storage adapter. Only managed interactive applications are eligible. There is no change to self-hosted storage.

## Release

1. Run `node --test tests/document-edits.test.ts`. Confirm the existing deployment has the required managed storage bindings and points to the expected intake entry.
2. Use a private export of the current Worker. Preserve the main module, other modules, flags, scheduled handlers, rate limits and bindings. Move the previous intake entry to the intake core module in the release directory once.
3. Build the new intake entry from the backend root with `esbuild deployment/document-edits/entry.mjs --platform=node --format=esm --bundle --external:./intake-core.mjs --outfile=release/intake-entry.mjs`. Stop if the deployed version changed. Deploy to the existing Worker and check preflight, unsigned denial and the unchanged intake routes before publishing the web client.
4. Verify an editable draft, a replacement failure, removal and a file-only correction with separate test identities. Keep existing receipts untouched. A rollback must preserve database history and leave pending cleanup accessible.

An unused replacement reservation can be cancelled. An uncertain transfer requires reconciliation. Resume only after checking the current record. A pending removal can be resumed against the exact original generation. The charge remains until the signed absence observation commits. Never free capacity by manually changing reservation flags.
