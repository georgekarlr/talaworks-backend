# Paired Worker rehearsal

This is an offline test of a specific update to an existing Worker. Run with Node 24 from the backend root. There is no upload or database connection. Keep the private export, both sets of checksums and any deployment metadata outside the public repository. Only use trusted release inputs.

## Inputs

- `PRIVATE_MODULES` is a directory containing exactly the 25 exported JavaScript modules as regular files. Preserve the original bytes and module names. Never include a binding value, environment file or credential in the directory.
- `REVIEWED_MANIFEST` points to the separately reviewed private manifest. Schema 1 contains the entry, a SHA-256 map of every baseline module, an overlay map of the four expected replacement digests, and the observed runtime including the active version split. Treat it as a trusted input. Do not generate expectations from the build being tested.
- `OBSERVED_VERSION` is the active version ID independently read from the deployment immediately before the run. Stop on a traffic split or changed version. Additionally compare the live binding names, types, service targets, rate limits, handlers, routes and schedules to the reviewed environment. The CLI cannot attest to a live deployment.

```bash
set -eu
npm ci --prefix deployment/paired-release
node --test deployment/paired-release/assemble.test.mjs
node deployment/paired-release/rehearse.mjs "$PRIVATE_MODULES" "$REVIEWED_MANIFEST" "$OBSERVED_VERSION"
```

The tool checks the full baseline, builds the intake core twice with esbuild and reads the three corresponding billing modules. It requires exactly those four replacements, identical builds and the expected candidate checksums. The existing document handler, storage adapter, scheduled handler and main module stay in place. Check the manifest and source commits again if any comparison fails.

The runtime uses the top-level Worker, synthetic requests and intercepted outbound HTTP. It checks output route admission, six read paths, redirect handling, actor mismatch, viewer scope and malformed order rejection. It then reloads the baseline in a fresh local runtime and repeats the legacy route checks. Temporary module directories are removed after each run. Scheduled delivery, actual providers, live traffic switching and database recovery require separate evidence.

## Database rehearsal

Install backend dependencies with `npm ci`. Run `node --test tests/action-center.test.mjs tests/queue-recovery.test.mjs` in a disposable checkout. The Action Center fixture reconstructs the dashboard body from the relevant SQL patches. It checks the approved body digests, migration, savepoint rollback, reinstallation, duplicate rejection, permissions, old clients and actor scope. The recovery test uses only synthetic data.

The read-only SQL check returns a structural status and a SHA-256 digest of the UTF-8 procedure body. Compare both with the target's reviewed evidence. A different digest needs investigation before applying anything. Digest equality covers the procedure body only. Verify actual grants, dependencies, migration history and account behavior on the isolated target. Do not use the fixture against a hosted database.

### Optional native PostgreSQL 17.12 check

The default Action Center and queue session tests use PGlite. To repeat both against the reviewed PostgreSQL server version, install the backend dependencies and provide a trusted local PostgreSQL 17.12 distribution with pgcrypto. Use a non-root user. From the backend root run the following with the absolute bin directory for that installation.

```bash
TALAWORKS_TEST_PG_BIN=/absolute/path/to/pgsql/bin \
  node --test tests/action-center.test.mjs tests/queue-session.test.mjs
```

The helper creates a new cluster per test in the local temporary directory, authenticates with a temporary random password and listens only on IPv4 loopback. It verifies the server version and address before running the synthetic fixtures. It stops and removes its cluster on normal completion or test failure. It takes no database URL, hosted account or existing data directory. The two suites independently check the dashboard migration and queue permissions. The backup archive test remains specific to PGlite.

A pass does not validate hosted migration replay, real accounts, provider configuration, recovery times or production rollout.
