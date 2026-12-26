# Group setup and session restoration

The deployed Worker rejected the redirect option before sending either group setup request. Both endpoints now use manual redirect handling and reject redirects without forwarding credentials. The session cookie records the previous access token deadline. A valid encrypted cookie can request a rotation after that deadline. The provider must issue fresh credentials and the account, identity, issuer and session must still match. Browser cookie lifetime and explicit sign-out are unchanged.

From the backend root use Node 24, esbuild 0.25.12 and Miniflare 4.20260730.0. Supply only the seven modules from the previous form designer release in a private directory.

```sh
node --test tests/device-continuity.test.ts tests/form-design.test.ts tests/intake-policy*.test.ts
node deployment/group-session-repair/build.mjs designer release
node deployment/group-session-repair/check.mjs release
```

The build checks both manifests before writing a new directory. The runtime test intercepts all upstream traffic. Use the same entry point, runtime flags and inherited bindings. Check the deployed hashes after switching traffic. To roll back, restore the previous Worker version. There is no database migration or change to group availability.
