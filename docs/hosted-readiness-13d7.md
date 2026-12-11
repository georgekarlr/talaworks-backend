# Consolidated local acceptance and hosted readiness — 13D7

Status: **LOCAL REGRESSION ACCEPTED / HOSTED ACTIVATION NOT ACCEPTED.** 2026-12-09. This is a review record, not permission to deploy, change existing live configuration, create credentials, apply migrations, or run a hosted write trial.

## Immutable local evidence

13D6Z commit 6e45ffd5159bcb51ac887a4f5dde291b6a68062b; Backend CI [48237162514](https://github.com/georgekarlr/talaworks-backend/actions/runs/48237162514), Workers [48237161885](https://github.com/georgekarlr/talaworks-backend/actions/runs/48237161885), SQL [48237161750](https://github.com/georgekarlr/talaworks-backend/actions/runs/48237161750): all passed. Runtime logs explicitly confirm prepared multipart receipt recovery and unrecorded finish quarantine, storage-edge reconciliation, ledger contention/freeze and stale proof races, synthetic delayed initiation and held effect, sealed synthetic release and stale owner rejection, and five private SQLite records with seven lost acknowledgment boundaries, transaction rollback, stale non-anchor restore, restart and no unregistered mutation bypass. These are local synthetic tests with external networking disabled; no provider cessation or hosted deployment proof.

Latest runtime process samples (20 ms interval): single transfer baseline 74,296 KiB, sampled peak 217,832 KiB, 29 samples; multipart baseline 75,144 KiB, sampled peak 190,996 KiB, 23 samples. Descendant workerd process RSS, not per-isolate memory or upper bound. Cannot compare directly with isolate memory limit or infer safe production concurrency. No new traffic budget selected.

Frontend draft review head 6137a2afe91516598fa41c736e10e118056154d1, Frontend integration review 47977689111 success. Existing design and filename privacy retained; frontend release and dependency lockfile review remain separate. Neither draft PR merged.

## Read-only hosted discovery disposition

A scoped metadata-only Cloudflare inspection on 2026-12-09 established that the expected frontend project, canonical hostname and API Worker target exist; the prior 2026-12-04 inventory is historical, not the current deployment state. Reviewed compatibility flags were present. No matching application Durable Object namespace or binding was established from returned metadata. This does not prove absence of other deployments, routes, credentials, older execution paths, or storage capability activation. No immutable deployed bundle/source hash parity, release-gate truth or complete route inventory verified.

Supabase project-name discovery across available connections did not uniquely identify the expected application project. No database query, Auth configuration retrieval, role audit, or user-data access attempted against an unconfirmed target. Require exact project identity and scoped authorization before further inspection. B2 account/bucket/keys, terminal execution guarantees, and independent witness administrative boundary remain unverified. No B2 provider credential or object content retrieved. Do not infer target from region or a similar project name.

Detailed live account identifiers, binding values, private deployment metadata, project lists and credential information must remain outside public Git. Retain only sanitized findings here. No live mutation performed. Current deployment is not assumed to equal review candidate or known gate-off configuration; verify independently before any change. Candidate activation remains prohibited.

## Acceptance ledger

| Gate | Current state | Required next evidence |
| --- | --- | --- |
| L0 | PASS local only | Preserve exact tested commit/bundle and complete regression logs |
| H1 | PARTIAL read-only discovery | Confirm correct DB and bucket; exact deployed source/binding/route/gate inventory, existing backups and permissions, no secrets in public Git |
| H2 | OPEN | Independent administrative restore boundary and authenticated monotonic anchor; demonstrate non-common rollback protection |
| H3 | BLOCKED | Actual all-path durable execution ownership and independently established remote cessation, including B2 outstanding accepted operations |
| H4 | OPEN | Hosted per-isolate memory/CPU/subrequest/latency/slow-client and concurrency evidence under approved workload; no process RSS substitution |
| H5 | OPEN | Actual narrowly scoped Auth issuance and RPC/B2 identity parity, ordinary Auth unchanged, separate cleanup credentials |
| H6 | NOT AUTHORIZED | Explicit isolated synthetic hosted trial approval; no live user data; agreed limits and rollback |
| H7 | NOT ACCEPTED | All prior evidence, exact immutable release parity, frontend lockfile and review approval |

## Decision and sequence

Stop adding further synthetic trust roots. Retain existing Pages/API/DB/B2 architecture and current UI. Prioritize H1 identity and provenance before any provider changes. Review scope and evidence privately; independently establish witness protection and provider cessation semantics. If B2 terminal execution cannot be proved, leave unknown outcomes quarantined and do not enable actual recovery. No new provider/service chosen, no costs incurred by provisioning, no new credentials. Only after explicit isolated trial authorization and resolved trust assumptions consider a bounded hosted trial. Existing deployment state is not modified by this review.

Before: local acceptance documented across many milestones; hosted metadata stale. After: consolidated local log evidence, partial fresh read-only metadata discovery, explicit gaps and next decisions. User-facing behavior, filename privacy and user manual unchanged. Technical documents updated; no production code/config/schema/deployment changes.

### 13D7A — deployed provenance and exact configured database identity — 2026-12-09
13D7 57004d1d24d4af99fc4201538580bd7736af6667 passed Backend CI 48239308725, Workers 48239308623 and SQL 48239308543. See [hosted provenance review](hosted-provenance-13d7a.md). Reviewed CI archive/module checksum and PR merge tree verified. Retrieved hosted script module differs from reviewed artifact; version-specific serving parity and effective flag discrepancy unresolved. Configured Supabase reference matched exactly one project, bounded SELECT-only catalog audit found all 37 reviewed public RPC names and existing restricted roles; no authorization/behavior proof. B2 account access unavailable through discovered connectors; operator metadata required. H1 remains partial, H2–H7 not accepted. No live mutation, credentials, UI/manual or deployment change.

### 13D7H — consolidated machine identity acceptance and operator handoff — 2026-12-09
13D7G 0965127be283be7b84192353b43c7ea21e019bb0 passed Backend CI 48247855388, Workers 48247855398, SQL 48247855464. Verified actual SQL log markers for purpose-separated ownership, exact 122-signature matrix, exact direct data matrix and disabled installation, synthetic token hook and existing domain regressions. See [consolidated machine readiness and operator evidence checklist](hosted-machine-readiness-13d7h.md). L0 local pass only; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted. No new hosted inspection or live mutation in this increment. Next evidence intake, not automatic provisioning or further synthetic layers. Missing management-plane/Auth/backup, serving provenance, independent witness and provider cessation evidence remain hard blockers. UI/manual unchanged.
