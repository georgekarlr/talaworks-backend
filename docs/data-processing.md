# D1 processing candidate
Depends on all C2/C3/D1 data-intake candidates. Processing HTTP flag false and private processing gate false; existing intake gate also required. Publish only while paused. Owner/Manager may open intake only with saved form matching published version and nonempty verified allowlist or confirmed open mode; explicit confirmation and group revision, pause blocks create/save/submit but does not hide confirmed records. Eligibility remains current and separately editable; published fields remain immutable. Staff list scoped to active organization membership and explicit group grants, no draft metadata. Staff detail loads original metadata snapshot and server-authorized commands; Viewer read only; Processor start review; Owner/Manager/Approver start review, approve/reject, close; all self-processing blocked, archived read-only. Decisions and closure require applicant-visible reason. Received -> in_review -> approved/rejected -> closed; original receipt unchanged, no files/output/release, no reopening. Append-only history retains private actor IDs, applicant sees only state/reason/time. Closure enables after_closure repeats; no_repeat remains blocked. Lock order org/group/submission serializes processing and applicant commands.

## Staff queue pages

The original staff list returns up to 100 recent entries. The optional read-only route `GET /api/v1/organizations/{org}/data-received-pages` starts at the newest submission. Append `/{nextAfter}` to read the next page. A null continuation ends the list. Each page rechecks the signed-in member and their group grants. An inaccessible boundary returns a conflict so staff can restart at the latest page. Filters and counts apply to the loaded page.

The database change in [D1 received pages](sql/d1-received-pages.sql) follows D1 processing. It grants an authenticated RPC subject to the existing intake, processing and access checks. HTTP flags alone do not block direct calls to an installed RPC. Verify in a disposable database with [the regression fixture](../tests/sql/received-pages-regression.sql) after the D1 prerequisites.

Update clients before advertising the optional `receivedPages` capability. After database review, Worker routing requires `TALAWORKS_WORKER_RECEIVED_PAGES_REVIEWED=true` alongside the existing processing reviews. The standalone server uses `TALAWORKS_RECEIVED_PAGES_ENABLED=true` with processing enabled. Both default to off. No production migration, deployment or activation was performed. Direct-provider verification, concurrent checks and production review remain open.

### Applicant confirmation on open decisions

Clients can request confirmation details on either staff list with `Accept: application/json;profile=talaworks-closure-v1, application/json`. Both clients and servers still support the original list. The standalone server setting `TALAWORKS_RECEIVED_CLOSURE_ENABLED` and Worker review setting `TALAWORKS_WORKER_RECEIVED_CLOSURE_REVIEWED` default to off. The existing processing and paging requirements still apply.

The [closure projection](sql/d2-received-closure-candidate.sql) follows D1 received pages and D2 output acknowledgment. Its authenticated database function first reads the caller’s authorized list, then joins only those rows to receipts in the same snapshot. Direct database execution becomes available to authenticated callers on installation, independently of HTTP settings. Access checks run inside the database. No deployment or activation was performed.

Only approved and rejected submissions carry `closureStatus`. An approved submission may be `awaiting_confirmation`, `confirmed` or `not_required`. A rejected submission always uses `not_required`. This field confers no permissions. The case detail still determines available actions and the database checks closure at write time.

Run the [disposable approval checks](../scripts/check-approval-journey.mjs) for both receipt policies, role revocation, a confirmation on a second page and a boundary outside the caller’s groups.

## Applicant submissions and group activity

The optional `applicantPages` capability depends on data intake and works independently of staff processing. The authenticated actor determines the applicant for both reads. Neither route accepts query parameters. Summaries exclude answers, creation keys, discarded drafts and applicant identifiers.

- `GET /api/v1/data-submission-pages` reads up to 100 summaries, newest creation time first. Append `/{nextAfter}` to read the next page. The server resolves the timestamp using an existing row belonging to the caller. If the boundary is no longer available, restart from the latest page.
- `GET /api/v1/data-intake/{org}/{group}/my-activity` returns the caller’s current draft and most recent receipt by submission time, when present. This lookup spans form versions and previous pages. It does not decide eligibility. The draft command checks all applicable repeat rules.

[Applicant SQL](sql/d1-applicant-pages.sql) follows D1 intake. The authenticated database functions check the intake gate even for direct RPC calls. Verify using the [isolated regression](../tests/sql/applicant-pages-regression.sql). Update clients before advertising the capability. The Worker uses `TALAWORKS_WORKER_APPLICANT_PAGES_REVIEWED=true` with its intake reviews. The standalone server uses `TALAWORKS_APPLICANT_PAGES_ENABLED=true` with intake enabled. Both default to off. Existing clients can still request the original recent list. Production migration and activation remain pending.

## Repeat application status

With `repeatStatus` available, a form requiring closure uses `GET /api/v1/data-intake/{org}/{group}/my-repeat-status`. This authenticated read returns the same draft and latest receipt summaries as group activity, the number of applications still open and the newest open receipt with its state. All fields use one database snapshot scoped to the caller and group. No query parameters or applicant IDs are accepted. The existing draft and submit commands recheck the repeat policy when saving a new application.

[Repeat status SQL](sql/d1-repeat-status.sql) follows D1 processing and applicant pages. It requires both database gates, including on direct authenticated calls. [Disposable regression](../tests/sql/repeat-status-regression.sql) covers older open applications, closure, repeat submission, retry and account isolation. The Worker requires processing, applicant pages and `TALAWORKS_WORKER_REPEAT_STATUS_REVIEWED=true`. The standalone server uses `TALAWORKS_REPEAT_STATUS_ENABLED=true` with the equivalent prerequisites. Both default to off. Without the capability, clients retain their previous latest-receipt check. Production migration and activation remain pending.

## Exact receipt lookup

With `receiptLookup` enabled, the signed-in client sends a JSON body containing only `receiptId` to a read-only POST route. The full receipt stays out of request URLs. Partial searches remain local.

- `/api/v1/data-receipt-lookup` checks submitted applications belonging to the caller across organizations. It requires data intake.
- `/api/v1/organizations/{org}/data-receipt-lookup` additionally requires processing. The caller must be a member of that organization with the same explicit group access required by Received.

The response contains a null match for absent and inaccessible receipts. A match supplies only the receipt, submission, group and organization IDs. The existing detail route independently checks access. No public lookup is added.

[Receipt lookup SQL](sql/d1-receipt-lookup.sql) follows D1 processing. The authenticated database function enforces the applicable database gates even when called directly. Run the [isolated regression](../tests/sql/receipt-lookup-regression.sql) after installation in a disposable database. The Worker uses `TALAWORKS_WORKER_RECEIPT_LOOKUP_REVIEWED=true` and the standalone server uses `TALAWORKS_RECEIPT_LOOKUP_ENABLED=true`. Both default to off. Production migration and activation remain pending.
