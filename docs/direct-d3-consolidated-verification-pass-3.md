# D3 consolidated verification — pass 3

## Goals and decisions
Reconcile the browser wire adapters with the inactive backend candidate route inventory, pure validators and transport bounds. No new endpoint, permission, provider operation, schema, public forwarding, UI design or activation.

## Actual static source checks
- Compared frontend main 0f4a39d078e4a5faee429b252eef5b010f85db69 with backend stage-1 a5d8fef4c63c104de06968ca8b1413b3746cd1fb.
- All 36 metadata endpoint names and paths matched. All 14 operator/retirement adapter paths matched backend routes; there were no unmatched backend metadata/operator routes. All 13 attachment route kinds had a corresponding adapter method; reviewed suffix/method conventions and binary/JSON request shapes. Total 63 candidate route templates (multipart part 1 and 2 use one template). These are static comparisons, not HTTP execution.
- Compared 13 pairs of browser/backend contract modules: applicant, staff, owner command, owner admission, conversation/assignment, attachment core, attachment read, cancellation, retirement, recovery continuation, candidate discovery, owner limits, MIME formats. Normalized non-import/comment lines matched in ten pairs; three intentional differences include private target parsing omitted in browser, browser publication target type, and typed recovery row projection. This comparison was a line-level source inspection, not proof of equivalent runtime semantics.
- Reviewed current multipart work/status contract, receipt scopes, fixed request prefixes and pinned capability gate; no alternate provider endpoint added.

## Specific causes and solutions
1. The browser download transport checks Content-Disposition for the exact literal attachment. The backend candidate sets that header but did not expose it to browser code for cross-origin responses. The default CORS safelist does not include Content-Disposition or Content-Encoding. Expose only these fixed receipt headers on the validated binary success path, only for the configured frontend origin. No wildcard, filename, credential, public access or change to provider authorization. Same-origin forwarding remains unaffected and production forwarding is still disabled.
2. The frontend closed reservation page accepted an 8 KiB response while the backend admitted 4 KiB. Align the browser bound to 4 KiB, without increasing server limits. Existing bounded page of ten exact rows remains within the intended cap. No changes to actual row eligibility.

## Architecture
```mermaid
flowchart LR
 U[Existing UI] --> G[Hard-off capability guard]
 G --> C[Fixed browser adapter and exact parser]
 C --> R[Bounded serving route]
 R --> S[Signed private SQL / provider-specific lane]
 S --> R
 R --> H[Validated response and narrow CORS receipt headers]
 H --> C
```

## Implementation sequence and remaining work
1. Compare metadata and operator route paths, attachment route kinds and public validators; do not mirror private credentials/coordinates.
2. Correct the success-only CORS header exposure and browser bound; add route inventory and source regression tests. No new UI; manual unchanged.
3. Continue frontend composition and project TypeScript audit. Full browser CORS exercise, actual HTTP route coverage, payload boundary tests, full CI/build, SQL integration, authorization and concurrency remain necessary. Independent distributed fencing and production forwarding/activation review remain blocked.
 
## Limits
Static audit only. Added tests not executed in full backend environment. No live API, PostgreSQL, provider, migration, deployment or activation. No claim that every nested SQL projection or actual runtime byte bound was verified.
