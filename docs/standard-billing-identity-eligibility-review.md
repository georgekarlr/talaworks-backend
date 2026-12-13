# Identity eligibility concurrency (disposable review)
2026-12-13. [Backend CI 49106297951](https://github.com/georgekarlr/talaworks-backend/actions/runs/49106297951) at 392b126fcb72e1b1d261881f2c34863c67288ab0 passed all three jobs, 513 Node tests per runtime, 92 Python tests and 86 SQL sources; the four eligibility races passed. [Frontend CI 49106357757](https://github.com/georgekarlr/talaworks/actions/runs/49106357757) passed 176 tests. Automatic CI is active on the development branches.
## Goal, decisions, before and after
Previously the revision fence did not cover a nonpayer staff principal state or Auth user eligibility update. Add a scratch-only trigger function advancing every existing organization revision for principal state and Auth eligibility-field changes. This deliberately over-invalidates in the single-organization fixture; it is not a scalable hosted policy. Auth table owner can update its own synthetic rows; installer receives no Auth writes/trigger privileges, Auth owner receives no direct billing helper execute or schema access, fixture caller no direct access. Fixed scratch guard, explicit ACL checks. No production migration or runtime connection.
```mermaid
flowchart TD
 P[Principal state update] --> R[Private fixture revision]
 U[Auth eligibility update] --> R
 C[Concurrent scoped invoice review] --> R
 R --> S[Serializable conflict or current staff scope]
 S --> E[Exact evidence comparison]
 E --> D[Reject stale draft or nonpayable review]
```
## Specific implementation
1. Preserve 86-source prefix; append exact-pinned 87th source with scratch guard and two triggers. Observe lock conflicts, not mere timing.
2. Extend fixed driver mode: principal lock, Auth soft deletion and Auth ban of a nonpayer staff member. Auth mutation runs under the synthetic Auth table owner, after the writer holds the fixture organization lock. Check revision increment, stale confirmation conflict, fresh denial, one-staff price 4400 cents, no extra invoices and synthetic restoration. Prior four races run too. Expected final 19 quotes and 2 nonpayable invoices, isolated cleanup.
3. Trigger also detects changes to email, confirmation and anonymous flag, but these are not individually race tested; wall-clock ban expiry, allocation lifecycle, other write paths, multi-org scalability, time-of-check expiry and reverse ordering remain open. No user-facing operation or UI change, manual unchanged.
4. Expected 513 Node tests per runtime, 94 Python tests, 87 SQL sources, 3 additional connected scenarios. Native CI pending; existing automatically triggered workflow unchanged. No production activation, payment, migration or deployment.
