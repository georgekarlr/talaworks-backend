# Manual validation
No GitHub Actions workflow is configured for this implementation branch. Tests remain available for an authorized local environment: Node 22.18+; npm ci; npm test. For SQL, create a fresh disposable PostgreSQL database (never a production database), then run psql with ON_ERROR_STOP=1 for tests/sql/auth-fixture.sql, docs/sql/c2-identity.sql, docs/sql/c2-fk-indexes.sql, docs/sql/c3-group-directory-candidate.sql, and tests/sql/group-directory-regression.sql in that order. Fixtures roll back. Never run auth-fixture.sql on Supabase. The previous CI result was for the preceding revision, not the updated audit candidate. Verify actual Supabase Auth and concurrency separately before enabling the group directory. No automatic deployments.

For C3 intake settings, apply docs/sql/c3-group-intake-candidate.sql after the directory candidate in a fresh isolated fixture database. Run npm test manually. Verify restricted actor/role, cross-org and revision denial, empty default allowlist, eligible native principal independent of staff membership, archived group rejection and no public predicate execution before enabling.
Run tests/sql/group-intake-regression.sql against that isolated fixture database after the intake candidate. The test creates synthetic accounts and rolls back. Do not execute on the linked live project.

D1: after C3 settings, apply docs/sql/d1-data-intake-candidate.sql in a disposable DB. Gate defaults false. Only in isolated fixtures temporarily enable the singleton and mark the test group active; never do so on the connected project. Test snapshot immutability, stale rules, applicant isolation, required values, replay, repeat, revocation, and disabled direct RPC. No automated CI.

Run tests/sql/data-intake-regression.sql after D1 candidate on disposable fixture database. Checks gate, nonactivating publication, eligible draft, required values, zero as meaningful, replay, revision, repeat, submitted-record protection and applicant isolation. Not executed yet.

D1 processing candidate: apply docs/sql/d1-data-processing-candidate.sql after D1 intake in a disposable database; both gates default false. Verify activation, pause, group grants, staff transitions, self-processing, history and repeat after closure with synthetic accounts before enabling. No CI.
Run tests/sql/data-processing-regression.sql after D1 processing candidate in the disposable database; asserts disabled gate, publish/open/pause, explicit staff access, processor denial, decision-before-closure, applicant history, same receipt and after-closure repeat. Not executed yet.

D2 planning: apply docs/sql/d2-attachment-planning-candidate.sql only after D1 processing in disposable DB. Gate false by default. Verify scoped destination, owner-only paused edit, stale revision, no data-only opening with file plan, and no direct table access. npm test manually includes isolated verifier/plan validators. Do not treat fake scanner fixtures as actual malware scanning.
Run tests/sql/attachment-plan-regression.sql after D2 planning candidate; includes default gate, scoped destination, owner-only paused edit, revision, opening block and explicit data-only reset. Not executed yet.

D2.2: apply docs/sql/d2-attachment-publication-candidate.sql after D2 planning in disposable DB. Verify owner-only immutable version publication, destination readiness, stale revision, no opening, internal reserve privilege denial, gate, current version, slot/destination quota and concurrent serialization. Reservation function has no public HTTP/RPC, no release/commit. No synthetic scanner results count as real format validation.
Run tests/sql/attachment-publication-regression.sql after D2.2; includes owner/manager boundary, immutable publication, legacy-route bypass denial, private reserve gate, scoped replay, destination quota and slot count. Not executed yet.

D2.3: apply docs/sql/d2-attachment-transfer-candidate.sql only in disposable DB after D2.2. Verify gate/privileges, one claim across concurrent workers, generation binding, revision, eligibility and quota recheck, atomic commit and fail-closed lost responses. Provider key, bucket, scanner, real repository and route remain unconfigured. No CI.

Manual Node tests: tests/private-transfer.test.ts uses synthetic HTTP, store, repository and scanner responses only. Must test actual provider configuration and actual sandboxed scanner before enabling. Never send real case documents to a fixture scanner.

Run tests/sql/attachment-transfer-regression.sql after D2.3 in a disposable fixture database. Includes transfer gate and execution privileges, one claim, stored generation immutability, evidence mismatch, atomic receipt/revision/accounting, duplicate denial and eligibility revoked before commit. Synthetic fixture only; concurrency and actual provider tests remain required. Not executed yet.

D2.4 service: apply docs/sql/d2-attachment-service-candidate.sql after D2.3 only in a disposable database with role creation permission. Verify effective service-role grants, transaction-local claim isolation, direct RPC denial, route injection disabled by default, bounded request admission, status ownership, required committed slot counts and unknown-result readback. No live service login, pool or scanner configured.
Run tests/sql/attachment-service-regression.sql after the service candidate: owned status, opaque projection, role grants, discard protection and unresolved reservation readiness. Repository transaction tests use a mock driver. No CI; SQL remains unexecuted until a disposable PostgreSQL environment is available.

D2.5: apply docs/sql/d2-attachment-cleanup-candidate.sql after D2.4 only in disposable DB. Check claim/cancel race, released replay denial, known generation removal pending, expiry without release, exact absence proof, quota/slot accounting, draft discard and cross-account denial. Worker functions ungranted. Mock cleanup tests do not verify real provider deletion.

Private file lifecycle candidate follows D2.5 cleanup. Verify disabled gate and no app/service grants, current managed snapshot, draft creation replay, save, stale rules, required committed slot gate, unresolved removal denial, repeat and atomic receipt. No activation or public endpoints. Do not force groups active outside disposable fixtures.
Run tests/sql/attachment-cleanup-regression.sql after cleanup. Synthetic proof only; never a provider test. Not executed yet.

D2.6 cleanup worker: after D2.5 apply docs/sql/d2-cleanup-worker-candidate.sql in disposable database only. Verify role cannot access tables, transfer or impersonate applicants, can only read requested cleanup target and finalize exact evidence. Test actual provider lists/deletion/retention and uncertain outcomes separately using synthetic files.

D2.6 submitted downloads: apply docs/sql/d2-attachment-download-candidate.sql after cleanup worker; validate independent gate, applicant ownership, explicit staff group scope, missing/removed/uncommitted objects, direct target denial and revoked permission before send. Verify actual private storage and role isolation in disposable environment. No CI.

D2.6 mock tests: tests/b2-cleanup.test.ts covers complete re-list, unexpected generations, unfinished uploads, private scope, rejected/unknown deletion; tests/attachment-download.test.ts covers content mismatch and authorization recheck. Mock only. Real worker role, provider consistency, versioned delete and scanner integration still require disposable integration tests.

D2.7 scanner: on disposable Linux, install maintained distro packages bubblewrap, clamav, clamav-freshclam, python3-pil, python3-pypdf and python3-defusedxml; verify signature freshness, service sandbox support and unit tests (`cd scanner && python3 -m unittest -v test_structure`). The example systemd unit is not installed. Exercise real sandbox/ClamAV with harmless synthetic files and deliberately unavailable/stale signatures before configuring backend injection. Unit scanner verdicts are mocked; no production readiness implied.

Manual disposable SQL runner: `bash scripts/test-disposable-postgres.sh` on an unprivileged machine with local PostgreSQL tools on PATH. It creates a fresh socket-only cluster, clears inherited connection environment, executes each fixture at its matching schema revision, and tears down the cluster. Never accepts an existing database connection. Stops on first error. Not executed here.

Final boundary fixture runs after all candidates and verifies feature gates remain false, private attachment tables remain RLS-protected, and app/transfer/cleanup roles retain separate privileges. The runner retains its temporary cluster if shutdown fails rather than deleting an active data directory. No PostgreSQL execution here.

D2.8 runtime: execute d2-runtime-preflight-candidate.sql only after previous candidates in disposable environment. Test default startup without driver/secrets, explicit enablement rejection, dedicated login TLS/role preflight, scanner probe, matching destination and missing driver. The socket-only SQL fixture asserts admin cannot pass; positive direct TLS test requires a separate disposable hosted or TLS-configured DB. No live driver install or activation.

D2.8 additionally checks private B2 destination at startup using only authorization and bucket metadata, no file operations. Test mock/actual provider refusal and credential rotation separately; do not use live case documents.

D2.9: apply d2-file-service-candidate.sql after runtime preflight in disposable DB. File service grant boundary fixture runs last. Positive preflight/service route tests require a restricted TLS fixture login and actual provider/scanner dependencies. Check Owner-only open, current matching managed snapshot/destination, no direct authenticated service commands, ordinary D1 pause while runtime down, file draft ownership/repeat/save/submit/receipt replay, missing required/unconfirmed/removed file denial. No live activation.

D2.9 follow-up: verify attachment publication denied for previously used metadata versions (including discarded draft), and file lifecycle disablement blocks new reservations/claims while allowing prior cleanup. Run tests/file-lifecycle-repository.test.ts manually; mock pool does not prove SQL/TLS.

D2.10: append d2-byos-binding-candidate.sql and byos-binding-boundary-regression.sql to disposable runner. Verify no direct app/service access, immutable destination binding and tenant scope; exercise both keys with mock/real disposable B2 namespace, wrong account/prefix, public bucket, broad keys, credential rotation and no object requests on failed preflight. No BYOS runtime enablement; use synthetic files only in later integration tests.
