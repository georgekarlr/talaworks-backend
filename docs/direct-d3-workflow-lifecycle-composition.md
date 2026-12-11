# D3 lifecycle composition reconciliation and frontend preparation

## Goals and decisions
Separate owner metadata commands from the credential-bearing inspection worker without changing their candidate URLs. Revalidate the pinned actor centrally before any admitted response is released. Reconcile the unspent identity guard with the exact workflow reservation identity discriminator. Establish a source-only route and capability inventory, not a new public router or capability response. No live activation.

## Before / after and cause
The owner publication/admission/assignment and closed retirement actions previously ran through the inspection serving factory, although they require no provider secrets. They now have a distinct owner-only factory and route policy. Inspection remains restricted to recovery approval, discovery and read-only inspection; cleanup remains separate. The broker now uniformly verifies the actor/session after work, including metadata approvals lacking a handler-local final check. An unspent identity predicate previously matched object/reservation/destination/slot without the explicit reservation kind; it now also requires workflow. Existing hard-false flags and SQL authorization remain unchanged.

## Architecture
```mermaid
flowchart LR
 F[Future frontend adapters] --> O[Owner metadata factory]
 F --> A[Applicant metadata factory]
 F --> S[Staff metadata factory]
 F --> T[Attachment serving]
 F --> I[Read-only inspection]
 F --> C[Cleanup / external fencing]
 O --> B[Route-specific admission]
 A --> B
 S --> B
 T --> B
 I --> B
 C --> B
 B --> R[Canonical signed SQL]
 R --> V[Final pinned actor verification]
```
Each factory has its own request-local broker except the existing combined D2/D3 attachment factory; this diagram does not imply one shared distributed counter. SQL locks remain authoritative.

## Specific implementation
1. Move owner /owner/*, /admission/* and /reservations/* routes under the explicit owner surface; exact existing paths/methods/operations unchanged. Owner factory receives only Common (proof material, session verification, rate limit and HTTP). No provider credential loader. Inspection no longer admits owner paths. Cleanup and ordinary attachment route matrices unchanged.
2. Centralize post-work actor revalidation in the admission broker before closing the request transport. Any session mismatch or abort denies the response; a successful mutation followed by failed verification is an uncertain outcome, not permission to replay or release capacity.
3. Strengthen the prior unspent-retirement source candidate's exact object identity predicate to include reservation_kind='workflow', consistent with recovery scope. This is a correction to an unapplied candidate, not a live migration or release.
4. Add an inert source inventory helper for exact path classification. Ambiguous and unknown routes return undefined; recognized routes are explicitly unavailable. Separate future D3 capability keys default false. Existing legacy capability contract is exact and deliberately unchanged; frontend must not infer availability from route presence. Do not expose provider coordinates, keys, original filenames or signed envelopes. No automatic transport fallback.
5. Frontend integration sequence: inspect current apiContract and authorized HTTP client, add typed disabled-by-default D3 capabilities and request/response adapters, compose owner controls into existing group management, applicant guide/journey/form into existing applicant UI, staff review and official events into existing workflow UI, then attachment/recovery interfaces. Reuse existing visual design unless a missing interaction requires a new component. Update the manual only when user-visible behavior changes. Do not register live routes or activate any gate.
6. SQL dependency order: foundation and lifecycle/publication/transition/conversation/guidance, assignment/conditional publication/submission/detail/routes/guide/outcome directions, attachment ownership/reservation, hosted identity and accounting, private transaction/spend/receipt/signed wrapper, binding/completion/read/endpoints/cancellation, multipart ledger/publication/signed/serving, recovery inspection/removal/signed removal/continuation/evidence/expanded targets, retirement/unspent retirement, owner admission/extended readiness/serving/discovery, applicant/staff/conversation-assignment serving. This is a dependency grouping, not an executable migration list; reconcile precise prerequisite order, quota counts, exact SQL signatures and ACLs in consolidated verification. Do not execute candidates from this document.

## Limits and remaining work
81 proposed tables / 68 metered / 75 signed operations / 62 endpoint candidates unchanged. No live app entrypoint imports the new inventory. Actual distributed fencing authority remains external and unimplemented; cleanup cannot be activated on signature verification alone. SQL and TypeScript compilation, all historical candidate dependencies, concurrency and integration behavior remain unverified; this is a targeted source reconciliation, not a complete dependency audit. No tests, CI, builds, migrations, provider requests, credential access, deployment or activation. Existing frontend and user manual unchanged.
