# TalaBridge provider onboarding and recovery

[Partner contract](talabridge-v1.openapi.json) · [Host guide](talabridge-partner-api.md) · [Provider adapter](../src/bridge/provider.ts) · [Recovery worker](../src/bridge/recovery.ts)

Use these instructions for the server-side OpenID Connect profile. The partner backend retains its existing skin, SDK controls and navigation. The user authenticates on the provider's hosted page. Linking needs a separate native account confirmation and explicit consent for the displayed issuer, tenant and group.

## Check the target databases

Run the [read-only database check](../scripts/check-talabridge-database.sql) before setup and again after installation or an upgrade. It reads PostgreSQL catalogs only. Use separate connections to the two databases. The example uses locally configured PostgreSQL service names so credentials stay out of command history.

```sh
for service in talaworks_native talabridge_registry
do
  PGSERVICE="$service" PGOPTIONS='-c default_transaction_read_only=on' \
    psql -X -v ON_ERROR_STOP=1 -f scripts/check-talabridge-database.sql || exit 1
done
```

Check both result rows. A successful query can still report blockers.

| Connection | Required profile | Required blockers | What to check if it fails |
| --- | --- | --- | --- |
| TalaWorks application | `native` | `{}` | Application functions, group columns and the private confirmation table with a unique operation key |
| Partner registry | `registry` | `{}` | Registration, proof, grant, recovery, event, enrollment and audit tables and their key constraints |

Stop if either connection is missing, returns the wrong profile, reports a blocker or cannot run the check. A mixed profile means both roles share a database. Inspect the connection targets before applying migrations. Review public grants and access inherited by the `anon` and `authenticated` roles on private schemas and tables. Never repair a failed check by granting access to a web role.

The result covers the listed database structures and grants. Verify the actual service credentials, native session validation, tenant, group, role and allowed destinations separately. Keep management disabled until the hosted workflow and revocation checks below pass.

## Managed registration

Use this path for an owner-managed connection. It replaces the one-time manual register and grant calls below. The public partner API stays at v1. The owner command lives on the authenticated native API. The default application keeps the controls unavailable until the gateway advertises support.

1. Review the provider settings below. Register the exact HTTPS callback on the portal, store secrets and the broker key on the trusted host, and approve one organization, group, role and permission ceiling. Require a separate registration for each role. The owner can neither change destinations nor submit key material.
2. Install [the schema](../src/bridge/schema.sql) in a fresh private registry. An existing registry with recovery support needs [the management upgrade](../src/bridge/upgrade-management.sql) once. Apply the recovery upgrade first if the registry predates provider support. Use separate database roles and pools for native and registry operations.
3. Prepare an [approved partner](../src/bridge/management.ts) from the operator configuration. Choose a unique integration UUID and keep the reviewed registration immutable. Retain its public description until the owner revokes it. Discovery runs at registration and sign-in. An unavailable identity provider does not prevent revocation.
4. Mount [the portal login handlers](../src/bridge/host.ts) at POST `/bridge/v1/onboarding/{integrationId}/link`, POST `/bridge/v1/onboarding/{integrationId}/sign-in` and the exact registered GET callback. Route each callback to its approved profile. Keep the binding in a protected server session. Validate CSRF and the session in `session`, including ownership of the initiated profile. Bind `confirmNative` to that request and verify fresh native authentication, a usable independent sign-in method and specific consent for the identity and registration. Deliver sign-in proofs only to the confidential client through `signedIn`. The final redirect is fixed and carries no code or proof. Do not log query strings or sensitive headers.
5. Serve [the bridge host](../src/bridge/host.ts) behind admission controls. In Node, pass it to `partnerListener`. For Workers, use [bridgeWorker](../src/bridge/worker.ts) with request-local resources, Node compatibility and private PostgreSQL bindings. Use separate native and registry pools. Close both after each request. A portal login handler needs its own trusted session host. Never use the cookie-free partner listener as the browser's login host.
6. Wrap the native API transport with [withPartnerManagement](../src/bridge/gateway.ts) after native capability projection. Set the exact API and frontend origins and bind the private bridge service. Keep this wrapper unconfigured until the deployment passes the checklist. Use `nativeOwner` with the trusted native organization endpoint. The directory callback must resolve a display name and current eligibility from native account, group, membership, seat and subscription rules. Never use browser-supplied identities, email matches or fixture authorization.
7. Register from **Integrations**. Complete a consented portal link and review the request in the intended organization. Confirm a minimal grant, a denied command, a permission change and a revoked session. Verify callback delivery and denial after revocation. Confirm all roles against the deployment's billing, storage and membership policies before admitting users.

```ts
import {approvedPartner, nativeOwner} from '../src/bridge/management.ts'
import {createBridgeHost, createLoginRoutes} from '../src/bridge/host.ts'
import {partnerListener} from '../src/bridge/node.ts'
import {withPartnerManagement} from '../src/bridge/gateway.ts'

const partner = await approvedPartner(displayName, groupName, providerOptions)
const management = {
  partners: [partner],
  owner: nativeOwner(apiOrigin, trustedNativeFetch),
  person: readNativeDirectory
}
const options = {db, access, ...nativeTransactions, admit, management}
const bridge = createBridgeHost(options)
const privateListener = partnerListener(access.base, bridge)
const portal = createLoginRoutes({partner, session, signedIn, returnUrl})
const api = withPartnerManagement(trustedNativeFetch, {
  origin: apiOrigin, site: frontendOrigin, service: bridge
})
```

### Owner commands

POST `/api/v1/organizations/{organizationId}/talabridge` with native bearer authentication, JSON and `X-TalaWorks-Contract: 2026-11-30.v1`. The body always contains `expectedActor`. Mutations also need `client`, the current profile `revision` and `confirm: true`. An authenticated owner must match the selected organization. No partner proof authorizes management.

| Action | Additional input | Effect |
| --- | --- | --- |
| `list` | None | Show reviewed registrations and consented accounts for this organization. |
| `register` | None | Check provider metadata and keys and create one immutable registration. |
| `grant` | `enrollment`, `permissions`, `minutes` | Approve a request within 24 hours for 60, 1440, 10080 or 43200 minutes. |
| `replace` | `enrollment`, `grantId`, `permissions` | Retire existing sessions and issue a new grant with the same expiry. |
| `revoke_grant` | `enrollment`, `grantId` | End this account's access. A new request requires fresh consent. |
| `revoke_client` | None | Revoke the registration and all grants permanently. |

Management changes and audit records commit together. Verify the returned organization and actor. Refresh after a conflict or an uncertain result before issuing another command. A grant always includes `read`. Sending messages needs conversation access and acknowledgment needs result access. The enrollment reference identifies a specific request. Revocation does not remove the user's native identity or delete a case.

To stop new onboarding, withdraw the gateway capability and disable portal starts. To end existing access, revoke the grant or client first, then verify session and event denial. Keep the journal, confirmations and audit history for reconciliation.

## Connect an approved provider

1. Obtain the approved HTTPS issuer, exact authorization, token and JWKS endpoints, client ID, redirect URI, tenant claim and expected value. Register a confidential authorization-code client at the provider. This profile requires S256, `client_secret_basic`, an ID token signed with ES256 or RS256, a key ID, a single audience, `nonce` and `auth_time`. Check that discovery advertises the required methods. Keep secrets in the host's secret manager.
2. Configure one reviewed registration per deployment, group and role. The application client owns its own ES256 key pair. Give the broker a distinct ES256 signing key held on the trusted identity host. The issuer verifies the person, the broker signs the scoped handoff and the partner proves its client identity. The event sender has another key. Never expose tokens, codes, verifier values or private keys to the page or logs.
3. Run `openProvider` on startup. It checks the issuer, discovery metadata, exact endpoint pins, supported algorithms and published signing keys. A mismatch stops onboarding. Use the dedicated `register` operation once from trusted provisioning. Subsequent starts use the same approved configuration and keys. Rotate provider keys through its JWKS endpoint. Revoke and replace the registration for changes in scope or broker keys.
4. For a link, start from a protected native confirmation page. Pass the server-resolved principal and an unpredictable session binding. For regular sign-in, omit the principal. Send the browser to the returned authorization URL. The host must keep the binding in the server session and protect the initiating request against cross-site actions. Store no principal or permission claims in browser-controlled form fields.
5. At the exact redirect route, construct the callback using the configured public origin and received path and query. Use the same session binding. State expires in five minutes and is consumed before code exchange. The server verifies PKCE, signature, current issuer keys, tenant, subject, audience, nonce and freshness. A failed exchange requires a new sign-in. Return a clean redirect to the browser after server processing.
6. On a link, `confirmNative` must verify independent native reauthentication and collect consent for this identity. Use the returned identity ID to provision a separately approved, expiring grant. Sign-in alone cannot grant permissions. After a regular sign-in, pass the one-use proof to the partner backend over its authenticated server channel. Bind the resulting session to this user only. Confirm the group profile, test a denied action, sign out and verify the old token fails.
7. Revoke through `access.admin.revokeClient` or `revokeGrant`. A pending callback cannot establish a revoked client session. Periodically call `access.admin.prune` to remove expired flows, proofs and sessions.

```ts
import {openProvider} from '../src/bridge/provider.ts'
import {connectPartner} from '../src/bridge/partner.ts'

// Trusted identity host. All values come from operator and session configuration.
const provider = await openProvider({
  db, access, broker, clientId, secret: readProviderSecret,
  algorithm: 'RS256', tenantClaim: 'tid',
  endpoints: {authorization, token, jwks},
  client: {
    issuer, tenant, integrationId, audience: access.base, redirectUri,
    organizationId, groupId, clientKey, role: 'applicant',
    permissions: ['read', 'advance', 'submit', 'resubmit', 'results', 'acknowledge']
  }
})
// Run once during approved provisioning, not during every login.
await provider.register()

// Start handler. Pass nativePrincipalId only on a trusted link request.
const location = await provider.begin(sessionBinding, nativePrincipalId)

// Callback handler
const result = await provider.finish(sessionBinding, exactCallbackURL)
if (result.kind === 'linked') {
  await recordConsentForGrantReview(result.identityId)
} else {
  // On the confidential partner backend
  const session = await connectPartner({
    base: access.base, integrationId, redirectUri, signingKey: partnerSigningKey,
    handoff: result.handoff, nonce: result.nonce
  })
  await attachToCurrentSession(session)
}
```

## Recover across two databases

An HTTP response can disappear after a native write commits. The new profile records the application change and its confirmation in one native transaction. The bridge records completion and queues the event in a separate registry transaction. No distributed transaction coordinator is needed. The pre-existing HTTP adapter still requires manual review of ambiguous writes.

```mermaid
flowchart TD
  R["Reserve scoped request key"] --> L["Lock native operation"]
  L --> E{"Confirmation exists?"}
  E -->|Yes| C["Confirm journal and queue event"]
  E -->|No| A["Recheck current view and permission"]
  A --> W["Commit native change and confirmation"]
  W --> C
  W -->|Rollback| B["Wait for explicit same-key retry"]
  C -->|Registry rollback| S["Scan pending confirmations"]
  S -->|Proof found| C
  S -->|No proof| B
  C -->|Success| F["Read current authorized view"]
```

- For a new registry, install [the current schema](../src/bridge/schema.sql). For an existing v1 registry, apply [the one-time upgrade](../src/bridge/upgrade-recovery.sql) before starting the updated host. Never run both on the same registry. The upgrade keeps legacy pending writes outside automatic recovery.
- Install [the confirmation table](../src/bridge/native-receipts.sql) in the native application database. Use a private service role and a separate pool for each database. Keep both operation histories for the full retry and reconciliation window. No answers, file bytes or conversation text are required in confirmations.
- Compose [the server-only adapter](https://github.com/georgekarlr/talaworks/blob/main/src/server/partnerTransactions.ts) with the existing registry. The `authorize` callback must set the authenticated native actor on the supplied transaction, check the active account, group, membership and seat, and return a boolean. The adapter verifies the database actor, rechecks authorization before each write and uses the native workflow functions. The download callback must resolve the released object for this principal and application and verify its integrity. Do not expose a database connection to a partner.
- The native profile supports existing interactive data drafts, correction, messaging, direct handover, review, decision, verified outputs, acknowledgment and closure. File-intake draft submission and connected visits stay on the existing native path. Keep a deployment on its current profile if its workflow needs those capabilities.
- A retry must use the same request key, validator and payload. After a native rollback, a worker will never resubmit the original action. An explicit caller retry must still pass the current authorization and validator. After a native commit, the API or the recovery worker uses the existing confirmation without running the write again. A changed payload conflicts. Revocation blocks response replay and event delivery.
- Run bounded recovery sweeps with an operator-controlled job. Continue each sweep from its cursor. Start the next sweep at the beginning. If a native database is unavailable, retain the pending request and retry the read later. Investigate persistent missing or inconsistent confirmations. Never delete an ambiguous journal row to force a retry.

```ts
import {postgres} from '../src/bridge/node.ts'
import {createPartnerApi} from '../src/bridge/api.ts'
import {recoverPending} from '../src/bridge/recovery.ts'

const native = partnerTransactions({
  database: postgres(nativePool), authorize, download
})
const handler = createPartnerApi({db, access, admit, ...native})

let after: string | undefined
do {
  const page = await recoverPending(db, native.atomic.database, {after, limit: 50})
  after = page.after
} while (after)
```

## Verification scope

Run `node --experimental-strip-types --test tests/bridge-*.test.ts`, then the [paired SDK checks](https://github.com/georgekarlr/talaworks/blob/main/src/sdk/README.md#run-the-paired-checks). The issuer and partner listener use loopback. The paired runtime tests use two disposable databases inside a temporary PostgreSQL cluster. Native business functions run against fictional accounts, fixture billing and a temporary document store. The tests do not install a live provider, deploy a public endpoint or write production records.
