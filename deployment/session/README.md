# Browser session release

The direct authentication routes use the shared session handler from src/workers/device-session.mjs. The API issues a host-only session cookie on sign-in and on each successful rotation. A browser restart may end the session. Each renewal must arrive before the previous provider lifetime expires. The original identity, issuer, principal and session must match. Old seven-day cookies require a fresh sign-in.

For version 43, start with the verified version 42 modules. Preserve all bindings and compatibility settings. The subscription entry remains the main module. Copy the session handler unchanged as device-session.mjs. In annual-base.mjs replace the embedded device handler from the public selector comment up to the start of the readWorkerApiConfig function with the following import and one blank line.

```js
import {deviceAction,deviceEnabled,serveDevice} from "./device-session.mjs";
```

Verify every module against the checksums here. Run the session continuity tests and confirm normal sign-in, reload, cross-tab sign-out and account permissions with the frontend browser tests. If session restoration fails, the workspace stays closed. Roll back to version 42 if necessary. Users may need to sign in again.
