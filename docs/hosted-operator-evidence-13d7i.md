# Operator evidence intake and provenance reconciliation — 13D7I

2026-12-09. **PARTIAL READ-ONLY EVIDENCE / OPERATOR INPUT REQUIRED.** No hosted release, schema installation, credential setup or storage trial approved. 13D7H e89c9c8a006d06f37b429165799a164a94d92c69 passed Backend CI 48248482448, Workers 48248482526 and SQL 48248482519.

## Newly obtained evidence

Read-only Cloudflare deployment and version inventory confirmed one currently listed deployment version with 100 percent traffic, 20 deployment history entries returned and 24 version entries returned. The immediately preceding deployment's version reference is present in the returned version inventory. This establishes version-list presence only, not a tested rollback artifact, safe rollback, exhaustive history, or immutable source/content association. No commit reference was found in the active version's annotations. Current settings and active version bindings still return differing review flag values; effective serving configuration remains unverified. No live endpoint probe, rollback or redeployment performed. Attempt to enumerate historical workflow runs by date using the GitHub generic fetch connector was rejected as an unsupported URL; exact commit-specific workflow lookup remains available if the operator identifies the source revision. Do not guess an artifact from date, size or branch proximity.

The previously matched configured Supabase project still returns healthy metadata; 44 migration history entries were returned. This is migration history metadata, not proof that all recorded SQL matches current schema or that no out-of-band edits exist. The project response includes no Auth settings or backup/PITR inventory. The connected tools do not expose the required management-plane metadata. No database rows, application credentials or signing keys requested, no migration executed. Prior bounded catalog evidence remains dated and unchanged.

No new Backblaze account evidence or independent witness administrative evidence available. Previously discovered connectors do not provide B2 inventory. No provider guarantee for terminal execution established. H1/H5 remain partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted. No new gate accepted.

## Evidence intake requirements — operator action

Collect sanitized metadata privately, from the correct project/account. Record observation date, source and outcome. Report unavailable items as unknown. Do not disclose key material, tokens, passwords, customer files, user records or raw secret bindings. Do not enable features, generate keys, restore backups or roll back deployments to answer these questions.

| Priority | Evidence | Where to inspect | Required nonsecret result |
| --- | --- | --- | --- |
| 1 | Cloudflare deployment provenance | Existing Worker deployment/version history and original deployment record | Active version association with exact source commit and corresponding build artifact; prior version association and rollback review; effective flags reconciled |
| 2 | Supabase Auth | Existing Auth hook, signing and session settings | Hook enabled/disabled and function identity, signing algorithm/profile only, JWT lifetime, session policy; ordinary login/refresh baseline |
| 3 | Supabase recovery | Existing database backup/PITR dashboard | Current plan, available recovery point dates, retention, restore scope and any prior isolated restore evidence |
| 4 | Supabase API | Existing Data API settings | Exposed schema names and applicable access settings |
| 5 | B2 boundary | Existing bucket and application-key management metadata | Private bucket status, lifecycle/retention configuration, transfer and cleanup capability scopes; redact key values |
| 6 | External terminal execution | Provider documentation/support evidence for exact operations | Whether already accepted requests can be proved permanently terminated; if not, record not proven |
| 7 | Independent witness | Administrative ownership and recovery review | Separate writer, credential and restore domains; conditional advancement and recovery evidence |

No dashboard setting change is necessary to collect this information. The user or an authorized operator should supply only the metadata that is not accessible through the existing read-only connections. Private deployment identifiers and detailed account results remain outside public Git.

## Decision and stop boundary

Before: consolidated validated fixture evidence, no consolidated current version history or migration history observation. After: bounded deployment/version inventory and migration history confirmation; rollback candidate reference exists but is unverified as a safe rollback artifact. Auth, backup, B2 and independent recovery evidence still unavailable. Preserve existing UI, user manual, ordinary authentication and filename privacy. No production code change.

Next step depends on actual operator evidence, not another numbered synthetic milestone. Do not draft or apply a hosted migration, select a witness provider, create credentials or run remote storage operations merely because local CI is green. Once source provenance is supplied, compare the corresponding immutable artifact; once management-plane evidence is supplied, review it against the existing readiness checklist and determine whether a production-specific migration review can proceed. Unknown provider effects remain quarantined; no capacity release without actual cessation proof. No release date or acceptance promise.

### 13D7J — partial operator management configuration evidence — 2026-12-09
13D7I 202881d9e89ed77d034caa74338cd4b3be10367b passed Backend CI 48249974091, Workers 48249974070 and SQL 48249974042. See [hosted management configuration evidence](hosted-management-configuration-13d7j.md). Correct-target dashboard Auth hook/session/signing baseline inspected; asymmetric signing algorithm matches candidate verifier, actual issuance untested. Operator prefers Free-tier direct production and confirms no available backups; verified recovery remains a prerequisite, not waived by deployment preference. Data API summary differs from effective SQL EXECUTE counts; inspected catalog settings do not resolve exposed-schema list. Expanded dashboard selections needed. No hosted changes, no UI/manual change, no new acceptance gate.
