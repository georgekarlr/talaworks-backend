# Worker secret bindings and request-owned database candidate

This follows the confirmed Cloudflare Workers architecture. No Linux host required. No deployed Worker, secret issuance, Hyperdrive resource, database login or feature gate change.

## Decisions and architecture
Before: filesystem password/CA loading and process-wide Node pool. After: explicit role-specific Worker env secret values, default-off connection-only admission, one new pg Client per checkout, no reuse across requests or transactions, awaited owner shutdown. Keep existing restricted login names and direct Supabase endpoint derived from the Auth project. No connection-string, admin, service-role, insecure TLS or pooler fallback. Existing Node adapter remains unchanged.

```
Private API Worker request -> API-only bindings -> request-owned adapter
Private cleanup Worker invocation -> cleanup-only bindings -> request-owned adapter
 -> pinned pg Client -> strict TLS + same login/current role/DB + pg_stat_ssl
 -> existing transaction-local role / claims / manifest / canonical operations
```

The candidate requires socket encrypted/authorized evidence in addition to database SSL and identity checks. If Workers' pg/TLS implementation does not expose or enforce these properties, it must fail closed. No connection attempt or live CA verification occurred. Cloudflare documents native TCP/pg direct connections and recommends Hyperdrive; Hyperdrive is not selected yet because its transaction pooling and TLS/cache configuration require separate verification of the existing restrictions. If direct verified TLS cannot be established, evaluate dedicated restricted Hyperdrive configurations with verify-full, custom CA and caching disabled, including actual role/session/transaction evidence and connection limits. Do not reduce the database security contract to make the port work.

## Implementation order
1. Worker receives typed secret bindings via env. Connection-only review flag TALAWORKS_WORKER_DB_PROBE_REVIEWED absent/false returns null. All TALAWORKS_*_ENABLED flags must remain false. API has TALAWORKS_ATTACHMENT_DB_PASSWORD and TALAWORKS_ATTACHMENT_DB_CA; cleanup has TALAWORKS_CLEANUP_DB_PASSWORD and TALAWORKS_CLEANUP_DB_CA. Reject opposite role bindings. SUPABASE_URL supplies canonical project endpoint. These are proposed names, not actual deployed bindings. No values in Git, CI, chat, public Pages variables or browser bundles.
2. Source adapter wraps a static import of pinned pg (8.23.1), creates one physical client per checkout in request context, validates TLS and session identity before transaction use, destroys the socket on release, awaits close before next checkout and on owner end. Never retain I/O across requests. A failure or unsupported property is unconfirmed; no retry or fallback. Existing transaction functions remain authoritative; this is not a public query endpoint.
3. Validate candidate with source fixture tests; separately verify actual workerd bundling and real driver construction, native TLS negotiation including wrong-CA and wrong-host denial, connection limits, credential rotation and cleanup on target Worker. All gates stay off. Connection-only probe must remain private and operator-controlled, never exposed to browser. No actual operational connection or health capability advertised yet.
4. Confirm recovery point and operator secret delivery, then perform restricted role/ACL and transaction reset checks. Only afterwards adapt operational runtime and provider configuration, native multipart request handling, distributed admission and private cleanup invocation. No UI or user manual change.

References: https://developers.cloudflare.com/workers/configuration/secrets/ ; https://developers.cloudflare.com/workers/runtime-apis/nodejs/tls/ ; https://developers.cloudflare.com/workers/databases/connecting-to-databases/ ; https://developers.cloudflare.com/hyperdrive/concepts/connection-pooling/ ; https://developers.cloudflare.com/hyperdrive/reference/supported-databases-and-features/
