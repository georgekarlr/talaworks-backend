# 13D21F.5B — inactive canonical billing binding validation

## Goals and decisions
Prepare one shared, server-only configuration validator for the existing F.3 user and F.4 provider factories and the F.5A selector. Preserve the canonical production entrypoint, compatibility entrypoint, existing storage routes, capability response and all deployed settings. No route mounting, live credential provisioning, merchant access, database mutation, or payment operation. Retain the existing F.3 user proof key with its distinct user admission HMAC domain; do not introduce another user admission key without corresponding SQL review. Provider admission and settlement use independent keys and domains.

## Specific cause and before/after
Before: the two serving factories validate their own inputs independently, but nothing compares their project and merchant references or prevents reused credentials and limiter objects across the two lanes. The route selector has a separate gate function.
After: a pure shared release policy and composable binding validator require all coordinated review conditions before any billing credential is read. The validator reuses the existing API configuration parser, checks exact frontend/project identity, merchant-reference equality, distinct billing secrets and known auth/storage key separation, explicit supported payment methods, and distinct local limiter objects. It rejects unknown billing-prefixed bindings rather than accepting additional authority. All invalid reviewed configuration collapses to the same redacted error; disabled configuration yields undefined.

## Architecture
```mermaid
flowchart TD
 E[Future trusted Worker environment] --> G[Shared release policy]
 G -->|off| D[No billing configuration]
 G -->|reviewed| V[Strict binding validator]
 V -->|invalid| X[Redacted unavailable]
 V -->|valid user projection| U[F.3 user serving factory]
 V -->|valid provider projection| P[F.4 webhook serving factory]
 U --> B[Future F.5C canonical selector]
 P --> B
```

## General and specific logic
- Shared release policy is extracted without changing F.5A gate values. Gate-off does not parse billing credentials. The validator does not import the Worker environment, instantiate either serving factory or execute a network request.
- Project origin must equal the existing validated API configuration and the two lanes receive one shared publishable-key/project pair. Both merchant reference assertions must match; matching strings do not prove the provider credentials are for that merchant.
- Separate 32-byte nonzero lowercase-hex user proof, provider admission and provider ingress keys. Reject exact reuse with each other, the webhook secret, provider credential, and known auth/storage keys; reject malformed or trailing characters. No other authority passed through the binding projection. Format checks and equality checks do not establish cryptographic randomness or real key ownership.
- User and provider have distinct limiter binding object identities, also checked against existing auth/storage objects. Capture each validated method with its receiver without invoking it. This cannot prove distinct Cloudflare namespace IDs: independent namespace configuration and capacity/fairness verification remain deployment prerequisites.
- Use an explicit nonempty, duplicate-free allowlist of existing checkout methods. No default method or payment enablement is inferred. User configuration receives the user provider credential and proof key; webhook configuration receives only webhook secret, provider admission and ingress keys. Base projection drops auth issuance credentials because F.3 uses the canonical verified gateway only. Object projections and method lists are frozen; key byte arrays are fresh mutable copies (factories also copy keys). Callers must keep them server-owned.
- No capability projection or UI change. Existing Capacity & Billing design is retained; user manual unchanged.

## Verification
At head ed58d081877e6ed09b90158d0ab0e638fc94003f, local isolated Node 22.16.0 type stripping ran the committed focused suites: 25 passed, 0 failed, 0 skipped, 0 cancelled (8 new binding tests, 7 selector tests, 10 provider tests). The new binding validator, shared release policy, updated selector, new test and four existing API configuration/route modules were copied and verified using Git blob hashes. New binding module f8f9ce7240586e18dd31b7dcbd6f80e3e124686e; policy 5f94fbbea8feeeff9520a4100c9c68f2b539469e; selector f27c829b33bbdc485d5ff8f1cbddf56bd27eec74; binding test 2dbedb8fecaece7b129e9312e5ab20a4a9739451. Prior provider/selector harness still substitutes only the relevant API_ORIGIN and ApiError exports for unrelated transitive trees. No actual provider or DB requests; synthetic inputs and mocked dispatch/limiter/RPC ports. Node version below repository minimum; no full typecheck, full CI, Workers runtime or PostgreSQL verification. No workflow-dispatch run was returned for preceding F.5A head c942237dc988149aed4b86be0fbc6b8fe809c752.

## Next implementation steps
1. Obtain full backend/Workers CI and F.4/F.4.1 disposable PostgreSQL sequential and concurrent results. Resolve any failures; provider delivery schema and missing-evidence recovery remain unverified.
2. F.5C prepare inactive composition wiring and precedence tests across the existing canonical storage/compatibility dispatch; do not mount production until review gates and dependency acceptance are satisfied. Review physical rate limiter namespace isolation, merchant/project credential ownership, and supported runtime.
3. F.6 coordinate capabilities and DTOs with the existing frontend design; F.7 consolidated acceptance. All production gates stay off.
