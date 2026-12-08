# API-first storage transfer contract — candidate, not deployed

## Goals and decisions
- Keep existing frontend UI and private B2 object store. Supabase Data API transports metadata and atomic authorization; no PostgreSQL driver in the candidate HTTP transfer repository.
- Preserve existing restricted SQL service until replacement is verified. No browser grant, service-role key, shared JWT signing key, generic SQL/RPC proxy, or new live environment.
- Split transfer and cleanup machine identities. Do not enable a global Auth hook, provision credentials, change role grants, or change production flags during this slice.
- Supabase documents Custom Access Token Hooks and role-claim-based Data API authorization. Actual hosted-project issuance of the proposed custom role with <=300-second expiry, native active session and isolated registry membership remains unverified. OAuth authorization-code flows are not evidence of a client-credentials grant.
- References reviewed: https://supabase.com/docs/guides/auth/auth-hooks/custom-access-token-hook ; https://supabase.com/docs/guides/auth/auth-hooks ; https://supabase.com/docs/guides/auth/third-party/custom-oidc ; https://supabase.com/docs/guides/auth/oauth-server/oauth-flows . Changelog markdown retrieval unavailable; no new provider feature activated.

## Before and after

Before: browser -> Worker HTTP adapter -> restricted SQL login -> local transaction (role, verified user claims, runtime manifest, private function) -> B2 operations outside transaction -> separate evidence transaction.

Candidate: browser -> Worker HTTP adapter -> verify user session -> server-only machine token + exact named HTTPS RPC -> database guard + atomic transaction -> private B2 bytes -> machine-only stored-generation RPC -> reverify caller + trusted evidence commit RPC. Cleanup has a separate machine credential and a future separate RPC set. Browser never obtains machine token, provider generation, manifest or credentials.

```mermaid
flowchart TD
 UI[Existing TalaWorks UI] --> API[Worker exact API routing]
 API --> USER[Verify caller session]
 USER --> RPC[Fixed machine RPC client]
 RPC --> GUARD[Private machine guard and user/session check]
 GUARD --> SQL[Atomic scoped storage operation]
 API --> B2[Private B2 object bytes]
 B2 --> EVIDENCE[Server verified generation/hash/type]
 EVIDENCE --> RPC
 CLEANUP[Separate cleanup identity] --> CLEANRPC[Separate cleanup RPC boundary, future]
 CLEANRPC --> SQL
```

## Specific cause and solution
Live catalog review: attachment_bind_runtime requires session_user=tw_attachment_api_login and effective tw_attachment_service. The current SQL transfer transaction sets user claims and manifest transaction-locally; PostgREST runs as authenticator with a different effective role. A direct public wrapper around these functions will fail the login guard, and simply removing the guard would let a wider identity fabricate storage evidence. Existing record_attachment_stored is transfer-role only and deliberately persists the exact generation after a provider write even if the user's session has since been revoked. Keep it private; preserve recovery while requiring the new machine guard and exact reservation, attempt, object, destination and submission binding. Do not change current login guards until a separately reviewed dual-transport authorization design is available.

## Proposed exact RPC contract (not present in live catalog)
All calls POST, fixed names, JSON. Caller-scoped operations include p_actor, p_session, p_submission, p_manifest. The actor/session originate from the existing server-side verified user, not browser request fields. Machine-only storage operations require a separate verified machine JWT, not the caller bearer. The database must check both identities independently in the same transaction before changing user claim context.

| Proposed RPC | Additional arguments | Result |
|---|---|---|
| tw_attachment_http_transfer_probe | none | boolean |
| tw_attachment_http_cleanup_probe | none | boolean |
| tw_attachment_http_reserve | p_revision, p_slot, p_key, p_bytes, p_mime, p_sha256 | existing reservation projection |
| tw_attachment_http_claim | p_res, p_revision | existing transfer claim |
| tw_attachment_http_record_stored | p_submission, p_manifest, p_destination, p_res, p_attempt, p_object, p_generation; no user context | boolean true on exact recorded generation |
| tw_attachment_http_commit_verified | p_destination, p_res, p_attempt, p_revision, p_object, p_generation, p_bytes, p_sha256, p_mime | existing receipt |
| tw_attachment_http_read_target | p_attachment | existing internal read target |

No generic operation string at the database boundary. Explicit signatures and grants, private non-login function owner with minimum needed permissions, fixed empty search_path. Public wrappers should be invoker, callable only by intended custom role. Existing browser-authenticated public RPCs remain unchanged. No browser executable grants to private evidence functions. No role membership in existing restricted SQL roles for authenticator or browser roles.

## General and specific logic
1. Server-owned token provider obtains a verified short-lived machine JWT, pinned subject, issuer, role, audience, session_id, is_anonymous=false and lifetime <=300s. Candidate client validates ES256/RS256 against bounded fixed-origin JWKS on each RPC (no credential sent to JWKS); no cached authorization, redirects, retries, raw provider error payloads or arbitrary RPC paths. Performance review before adding any key caching; never cache session authorization.
2. Future DB guard verifies original signed machine claims, registered purpose, active machine auth account and exact auth.sessions record, not anonymous, banned, expired, disabled or enrolled as normal TalaWorks principal. Derive session_user and effective role from DB; never use caller-supplied claims for machine identity. Check guard before setting user claim context. Verify machine independently even when actor context is absent. Use transaction-local settings only. Explicitly handle revocation before subsequent writes. Do not grant arbitrary SQL or access to auth tables to machine role.
3. Actor-bound RPC independently checks active user/session, tenant membership, role, reservation eligibility, quota and revision, then validates manifest and destination binding. Existing domain function semantics and audit entries preserved; each operation atomic in one HTTP request. Provider IO stays outside SQL transaction.
4. Reserve and claim preserve idempotency/single-use. Known provider generation record binds exact submission/reservation/attempt/object/destination, persists after caller cancellation or revocation but does not publish attachment. Commit revalidates caller and trusted evidence, cannot accept a browser-supplied clean flag. Unknown outcomes remain charged and recoverable; do not blindly retry writes or delete objects.
5. Download target rechecked before serving validated bytes, keep no-store, use opaque identifiers and safe generated attachment labels. No original file name, provider paths, raw generation or credential displayed.
6. Remaining lifecycle, multipart, approval output and cleanup repositories need explicit equivalent contracts and recovery semantics before pg removal. If custom machine issuance cannot meet requirements, document restricted SQL-only Hyperdrive alternative and obtain architecture review rather than silently introducing unrestricted credentials. Hyperdrive is not an HTTP proxy and requires a driver.

## Implemented this slice
- Server-only candidate machine transport and five-operation HTTP repository, reuse existing typed transfer projections, verify actor before actor-bound operations, copy and validate manifest, constrain destination/receipt/evidence. Candidate not imported by Worker entrypoint, no real RPC calls, no config or deployment changes.
- Synthetic signed-token tests and repository mapping/denial tests. CI results pending. Existing restricted SQL transport remains unchanged apart from exporting reusable reservation parser.

## Next implementation sequence
1. Verify CI; audit live roles and function ownership and actual custom-role issuance feasibility without changing the production sign-in flow. Review existing hook settings without disclosing secrets. Design registry, guard and issuance proof in isolated synthetic SQL fixture, including disabled/wrong-purpose/revoked/ordinary browser tokens; no live role or hook until coordinated review.
2. Review each existing private function's login, actor, runtime, role and transaction dependencies. Add narrowly scoped guard and atomic wrappers in a candidate migration, independently test ACLs, original SQL regression, role isolation, denial paths, rollback and request-local context. Review advisories before any production schema change.
3. Wire the candidate transfer service only after the guard, exact wrappers, actual machine issuance and B2 private key scope are proven. Add binary-specific request size/framing and content validation; preserve separate file read/transfer capabilities, no private caching.
4. Port lifecycle, output and cleanup/multipart with their own scope and bounded execution. Confirm no driver import/use anywhere in target production bundle; remove package only when no remaining callers.
5. Update user manual only when user-visible functionality changes. Review full integrated UI build, security and data gates and run consolidated browser acceptance. Until then production stays closed, database flags remain unchanged, no manual per-feature test required.

## Database boundary fixture implementation
Implemented docs/sql/attachment-http-transfer-fixture-candidate.sql as a deliberately disposable-only candidate: requires current_database()=talaworks_attachment_http_fixture and fresh roles, no live migration. Five exact invoker public wrappers and separate transfer/cleanup boolean probes delegate to fixed private operations owned by a NOLOGIN, NOINHERIT, NOBYPASSRLS role. The guard checks original PostgREST role/session_user, purpose registry, exact signed-claim shape (simulated in fixture), enabled confirmed non-anonymous nondeleted nonbanned machine account, active session, no TalaWorks principal record. Actor context separately verifies active principal, account and session. Existing SQL-login functions remain untouched. Private binder checks exact destination manifest, matching physical bindings and active gates for actor-bound operations; record-only path can preserve known generation after caller revocation or gate closure, still requires live machine identity and exact physical reservation scope. Each RPC restores original request claims and manifest on normal return; errors roll back the statement. Registry starts empty, no authenticator membership granted by candidate. Fixture explicitly grants simulated role membership only in disposable database. Existing domain functions are modeled by minimal stand-ins to test authorization and rollback, not production business SQL parity. Live catalog shows auth.users and auth.sessions RLS enabled and owned by supabase_auth_admin; hosted support for narrow private-owner column grants and RLS policies is unverified. Candidate uses explicit column privileges and role-specific RLS policies in disposable fixture only. Actual Supabase token issuance, hosted auth policies, database owner/grant review, original domain-function integration and concurrent real-storage reconciliation remain blockers. No production changes. New storage SQL boundary review runs a fresh private Unix-socket-only PostgreSQL cluster with synthetic records; no external DB credentials or deployment. Tests check default no role membership, ACLs, exact machine role/claims, disabled registry, banned/ordinary accounts, revoked sessions, foreign actor and reservation, manifest mismatch, known generation after user revocation, commit rollback and context restoration.

## Versioned domain SQL integration and issuance candidate
Added disposable domain runner replaying 43 inputs (auth fixture plus 42 existing versioned SQL files) through D2 multipart committed cleanup. This reuses actual D2 domain functions rather than the minimal stand-ins from the earlier boundary fixture. Fixed prerequisite ordering in both runners: cleanup role and download gate must precede file lifecycle. The real-domain regression exercises actual reserve/idempotent replay/quota/claim/record/commit, rejects foreign actors/reservations and mismatched evidence, checks persisted revision/charge/audit, submits using the existing file lifecycle command and reads targets as applicant and authorized staff. All data, sessions and provider evidence are synthetic; no external network or actual provider write. The initial full replay stopped on the pre-existing migration ordering issue; corrected replay passed the hook fixture and transfer operations through commit, then real submission rejected a fixture with empty required metadata (correctly enforced Meaningful intake required). Corrected published metadata and saved draft values in e134c7eb5b1b1e3a7b5676f4f1482f3f77ffd7a8; fresh CI required. Added disposable-only token hook prototype with explicit Auth-admin-only execution, empty registry default, active confirmed nondeleted machine accounts, purpose from registry rather than user metadata, ordinary claims unchanged, password/refresh only for machine, capped exp without extending existing token, denial for unregistered custom-role claims. Hook SQL fixture passed in 47980671805. Supabase Custom Access Token Hook documentation describes required role/expiry/session claims but its example schema enumerates anon/authenticated; hosted acceptance of custom PostgreSQL role and per-identity capped expiry is not proven. No live hook, new role grants, Auth setting changes, machine credentials or database writes. Existing auth.users/sessions ownership and policies still need hosted review; no test database is retained. Do not apply any fixture candidate in production. User manual unchanged.
