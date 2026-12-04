# Cloudflare Workers runtime compatibility (supersedes Linux deployment assumption)

User confirmed Cloudflare Workers is the hosting architecture. Keep Pages + Pages Functions and existing Supabase/B2; no VPS, new server, purchase or container requirement. Read-only account inspection 2026-12-04: Pages talaworks exists, compatibility date 2026-11-30, main production automatic deployments enabled, no production Service binding in returned configuration and no identifiable standalone TalaWorks script in the seven returned Workers. Source Pages Function currently intentionally returns JSON 503, not a working upstream. This does not disprove an existing Worker in another account or unreturned configuration. Do not repurpose other projects. Existing Linux candidate units are historical, not the deployment target.

## Before and after
Before: Node server entrypoint and Linux-specific protected files/pools, Pages stub. After: separate nonoperational Worker entrypoint bridges the actual existing Node HTTP app with Cloudflare's supported httpServerHandler; Pages review candidate forwards only through an explicitly enabled named private service binding. No production configuration/deployment changes. Existing UI, API paths and user manual unchanged.

```
Browser -> existing Pages Functions (/api/v1)
         -> private Service binding (candidate, off)
         -> Workers API entrypoint (candidate, no gateway or storage)
         -> future request-scoped restricted SQL + B2 adapters
```

## Implementation sequence
1. Validate bridge using workerd via Miniflare on CI with synthetic no-network requests, no isolated database or deployed test environment. The simulator version is pinned to stable 4.20260730.0, compatibility date 2026-07-30 for this check; target deployed compatibility date/flags need separate verification. Test-only dependencies installed outside app, not an audited production dependency set.
2. Identify the correct Worker and binding target. If none exists in authorized account, review creating a private API Worker with no public workers.dev/custom-domain route and no automatic production route. Do not create resources as part of this increment.
3. Extract Worker-compatible configuration from typed secret bindings (not process-wide env or virtual POSIX files), strict admission and no credential logging; adapt DB connection lifecycle per request. Existing direct TLS, exact role membership, transaction-local settings and no service-role fallback remain requirements. Review node-postgres direct sockets versus Hyperdrive against certificate validation, session_user, connection limits, transaction pooling and cache semantics. No Hyperdrive adoption until those invariants are established. Do not use an admin key or open private tables via public RPC to simplify porting.
4. Port native request handling and bounded streaming for multipart; the Node bridge has different connection, Expect, Content-Length and socket behavior. Do not assume Node socket admission, process-level concurrency/rate limits, abort or deadlines are enforceable globally across isolates. Verify platform-wide rate limits, memory, body sizes, and subrequest limits before enabling. Separate cleanup from browser/API access, using a separately authorized Worker/service context. Preserve durable intent-before-mutation and canonical receipt rules.
5. Check recovery point, secure secret provisioning, direct TLS and provider evidence from actual Workers environment. Existing Linux CLI and systemd instructions are not Worker deployment steps. No secrets in Git, CI or frontend bindings. Verify exact Worker revision and rollback path, gate-off behavior, then review Pages Service binding and enable routing only after readiness. No live data mutation during compatibility tests.

References: https://developers.cloudflare.com/workers/runtime-apis/nodejs/http/ ; https://developers.cloudflare.com/workers/runtime-apis/bindings/service-bindings/http/ ; https://developers.cloudflare.com/workers/databases/connecting-to-databases/ ; https://developers.cloudflare.com/workers/configuration/secrets/
