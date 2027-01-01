# TalaBridge v1 partner integration

[Provider onboarding and recovery](talabridge-onboarding.md) · [OpenAPI contract](talabridge-v1.openapi.json) · [Isolated tests](../tests/bridge-partner.test.ts) · [Partner example](../tests/partner-fixture.ts)

This development profile resumes existing interactive applications. It uses the native application lifecycle for every read and write. Importing it does not mount an endpoint, run a migration, create a client or enable registration on Pages or Workers. The SDK and the partner backend must use the same contract.

## Boundaries

```mermaid
flowchart TD
  I["Approved issuer"] --> P["Partner backend"]
  B["Themed page or embedded view"] --> P
  P --> G["TalaBridge v1"]
  G --> A["Private grants and request journal"]
  G --> N["Native session for the linked principal"]
  N --> T["TalaWorks application service"]
  A --> Q["Delivery worker"]
  Q --> G
  Q --> W["Registered partner inbox"]
```

The partner backend holds its client signing key and delegated bearer. Authenticate the local user, protect state-changing portal routes against cross-site requests and bind every portal session to one delegation. Never proxy user-chosen origins, authorization headers, grants, principals or roles. The issuer, partner and event sender use separate ES256 key pairs. The host provisions verification keys out of band. This profile accepts EC P-256 public coordinates only.

## Compose a private host

1. Use an isolated PostgreSQL database and a dedicated service role. Review [the schema](../src/bridge/schema.sql) before installation. The test harness installs it in memory. Keep the inbox on the receiving partner's side in a real deployment. No browser or partner gets access to the service database.
2. Provide a trusted TLS origin, request limits, per-client and source throttling, a native account confirmation service and the [native lifecycle resolver](https://github.com/georgekarlr/talaworks/blob/main/src/services/partnerLifecycle.ts). Bundle the resolver with the approved native API origin fixed at build time. Resolve a short-lived native session by principal, group and role. Refuse missing or suspended memberships, insufficient seats and stale sessions. Keep native API authorization and storage checks enabled.
3. Compose the request handler in a separate process. An example follows. The access object's `admin` methods belong exclusively to trusted provisioning code. Mount only `handler` behind the selected deployment's verified TLS ingress, with a 64 KiB body cap. The dedicated Node adapter accepts the configured origin from the host.
4. Set up an explicit delivery worker, allowlisted outbound network destinations and an independent partner inbox. Use synthetic clients until live provider and operational checks have passed.

```ts
import {createAccess} from '../src/bridge/access.ts'
import {createPartnerApi} from '../src/bridge/api.ts'
import {partnerListener, postgres} from '../src/bridge/node.ts'

const db = postgres(pool)
const base = 'https://bridge.example.invalid/bridge/v1'
const access = createAccess(db, base, confirmNative)
const handler = createPartnerApi({db, access, resolve: resolveNative, admit})
const listener = partnerListener(base, handler)
```

For a server-held review and an independent check against the native session API, use the [confirmation adapter](talabridge-onboarding.md#confirm-a-connection-or-disconnection). Apply the [identity history upgrade](../src/bridge/upgrade-identity.sql) to existing managed registries before deploying the updated host. New installations include this table.

For direct provisioning, `confirmNative` receives the issuer, tenant, subject, requested operation and expected principal. Require a separate usable native sign-in method, a native reauthentication within 60 seconds and an explicit approval for precisely this link or unlink. Return the authenticated principal ID, authentication time in milliseconds and consent. Never populate this callback from partner request data. The native host owns the last-sign-in-method check. Unlinking revokes the external identity and invalidates all grants tied to that link.

## Provisioning and exchange

- Register one immutable client ID per deployment, group and role through `admin.register`. Supply the deployment audience, organization and group UUIDs, role, exact HTTPS redirect, approved issuer and tenant, public client and issuer keys and maximum permission names. Include exactly one fixed HTTPS destination when enabling events. Review destinations against the organization's network policy. Changing scope or keys requires revocation and a new registration in v1.
- For `admin.link` obtain a separately signed `talabridge-link+jwt` with the same claims as a handoff plus `principalId`. Consent and native proof are required independently. The mapping uses issuer, tenant and subject. Email has no effect. Grant a subset of the registration permissions with an expiry in milliseconds using `admin.grant`. Revoke the previous grant before replacing it.
- For sign-in, the provider issues `talabridge-handoff+jwt`. Set `iss` to the registered issuer, `sub` to the verified subject and `aud` to the exact deployment base ending in `/bridge/v1`. Include `tenant`, `integrationId`, `organizationId`, `groupId`, `role` and `redirectUri`. The partner backend signs a separate `talabridge-client+jwt` with `iss` and `sub` set to its integration ID, `aud` set to the exchange URL and `nonce` set to the handoff's `jti`.
- All three signed objects require a distinct canonical UUID `jti` and integer `iat` and `exp` in seconds. Future issue times and lifetimes longer than 60 seconds fail. Both sign-in proofs are consumed once in the session transaction. Obtain new proofs after an uncertain exchange. The bearer expires after at most five minutes or at grant expiry, whichever comes first. Store it only in the partner backend's session. End that session on sign-out. Use `admin.prune` to remove expired proof and session records.

```ts
import {connectPartner} from '../src/bridge/partner.ts'

const session = await connectPartner({
  base, integrationId, redirectUri, signingKey, handoff, nonce, signal
})
const profile = await session.request('/session', {signal})
const current = await session.request('/applications/' + applicationId, {signal})
// Close the session on logout, grant change or switch of account.
await session.close()
```

## Permissions and retries

Every grant requires `read`. Applicant actions are `advance`, `submit`, `resubmit`, `continue`, `decline` and `acknowledge`. Applicant `results` permits available released documents and is required for acknowledgment. Staff actions are `start_review`, `request_correction`, `handover`, `approve`, `approve_release`, `reject` and `close`. Both roles may receive `messages` for the current conversation, `message` to send with that permission, and `events` for their own confirmed commands. Record ownership, current task, independent review, visibility, eligibility and document checks still apply. Service discovery, new drafts, upload and output preparation stay in the native application.

Use the returned `validator` and one UUID `Idempotency-Key` per confirmed command. The validator covers revision, current permissions, assignment and output changes. Retry with the same key, validator and JSON values. A confirmed duplicate returns a fresh authorized read. A changed intent returns 409. Refresh after any conflict. A pending result requires a confirmation lookup or manual review, depending on the configured adapter. Never blindly repeat a write with a new key. No answers, messages or file bytes are stored in the request journal.

The journal reserves an intent before invoking the native API. The [two-database adapter](talabridge-onboarding.md#recover-across-two-databases) commits a confirmation with the native change. The bridge uses it to finish the journal and queue an event together. Recovery sweeps read confirmations without resubmitting commands. The HTTP-only path has no native confirmation record. Review ambiguous writes from that path against the native receipt and history.

## Delivery

Run `deliverNext` from a bounded worker with a dedicated signing key and a transport that enforces the registered HTTPS destination, network allowlist, timeout and no redirects. Delivery rechecks the active grant and native read permission. A signed hint contains a stable event ID, issue and expiry times, issuer, audience, integration ID, version, application, action, revision and sequence. Failed requests back off for up to five attempts. Inspect failed rows before an audited retry. Denied rows stay suppressed.

Call `receiveEvent` with a pinned key, issuer, destination and integration ID. Its `enqueue` callback must record a refresh job in the same database transaction as the inbox cursor. Acknowledge duplicates with a 2xx response. Refresh through the authorized API, including when a callback is missed. Events never mutate the case.

## Verify locally

```sh
node --experimental-strip-types --test tests/bridge-*.test.ts
```

The suite generates short-lived test keys, uses disposable PostgreSQL and runs the Node listener only on loopback. The [paired SDK guide](https://github.com/georgekarlr/talaworks/blob/main/src/sdk/README.md#partner-access) covers the full application and Chromium checks.
