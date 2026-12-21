# 13D21B — signed request destination scope

## Goal and decisions
Use existing real user JWT, fixed HMAC proof, shared PostgreSQL/RLS and private transfer credentials. No extra server, machine password, isolated database, backups, CI, infrastructure usage/billing/limits checks. No provider operation, secret provision or external RPC grant. Credential registry remains deployment-owned, not client supplied or stored in database.

## Before / after
Before: every signed domain call carried every configured destination; the 32 destination manifest was a deployment-wide application bound. After: exact admitted route yields a signed group/submission lookup; database resolves scope from authoritative rows and current applicant eligibility or staff role. Only nonsecret matching binding fingerprints return to the Worker. Select matching server-held transfer credentials and build request-specific runtime/manifest; existing domain checks reauthorize each actual operation. Group-level bound remains 32 and enabled verified destinations only. An empty or inconsistent scope fails closed; disabled historical destinations cannot currently be served through this path. No caller-controlled destination ID or automatic fallback. Config reader permits up to 1024 entries in deployment-owned inventory (application validation bound only, not an infrastructure capability guarantee). A larger catalog will require suitable trusted secret retrieval instead of giant environment values. No promise that a deployment can hold 1024 real secrets.

## Architecture
```mermaid
flowchart LR
 U[Actual verified session] --> W[Exact admitted route]
 W --> S[Signed scope RPC]
 S --> D[Database group/submission and role check]
 D --> M[Nonsecret fingerprint subset]
 M --> C[Server credential catalog]
 C --> R[Request-specific manifest and runtime]
 R --> P[Existing signed storage operations]
 P --> B[Private B2]
```

## Configuration / activation sequence
1. Installed 25th fixed signed RPC, no external execute. New private scope lookup has a fixed postgres definer for exact authorization; only the NOLOGIN/NOBYPASSRLS public wrapper owner may invoke it. Existing proof key empty; nonce/expiry/session requirements unchanged.
2. Worker selects only authoritative scope entries and matches fingerprints to existing pinned manifest and strict credential parser. Existing storage transport allowlist accepts new read operation; actual operation proof remains separate. No original filenames or secret values returned.
3. Secure provisioning still needs real group/destination identity, private B2 scoped credentials and independently established writer assurance. Use trusted secret management, never chat/Git. Existing intent key and proof key must be distinct random 32-byte secrets; key installation via authorized parameterized database operation, no raw value in migration history. Do not set release flags yet.
4. At integrated activation checkpoint, explicitly grant authenticated EXECUTE on the 25 exact wrapper signatures as their restricted owner, no schema/table/role grant or generic dispatch. Keep anon/service_role denied. Existing guards still require all lifecycle prerequisites including approved cleanup or retention policy; do not activate old machine path or imply accepted permanent retention. No grant script run here.
5. Resolve live payment/cleanup transport, safe activation, final packaging/deployment and finished-product testing. Scope authorization, payload shape, native bridge, inactive RPC ownership, storage operations and accounting untested. Global catalog remains in Worker memory; per-group bound and credential storage are remaining constraints. No builds, postchecks, tests, CI or paid resource changes.

## UI
Existing design and behavior unchanged. No manual change until rollout.
