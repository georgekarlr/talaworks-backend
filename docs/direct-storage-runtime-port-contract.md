# Direct runtime-port and capability contract alignment

## Goal / decision
Complete the source-level assembly boundary between the inactive storage serving composition and injected request-local runtime ports. Keep existing production routes, UI and user manual unchanged. No external configuration, provider operation, release activation, or intermediate testing.

## Before and after / cause
The serving factory accepted loosely related factories; there was no check that the constructed runtime's manifest matched the authorized selection. Metadata transport admitted multiple identity RPC names regardless of the incoming metadata route. The initial verifier's cooperative deadline could stall; broker error translation collapsed even known application errors. The historical capability contract expected four additional organization flags not returned by the current stage-1 app; the frontend did not explicitly type multipart flags.
Now a request-local assembly verifies port ownership, one runtime per context and the actual immutable manifest; reader selection checks the same IDs. Metadata names are derived from exact routes and rechecked by the outbound policy. Initial verification/rate callbacks race a deadline, subsequent verification receives the broker signal, and known application errors can reach the existing public error allowlist only when the transport scope has not failed. The stage-1 exact envelope recognizes six current base flags and twelve storage flags, retains the existing version, and supports only inactive storage projection. No new capabilities are advertised by live dispatch.

## Architecture
```mermaid
flowchart LR
 A[Inactive serving composition] --> B[Request context / ports]
 B --> M[Exact metadata RPC]
 B --> S[Authorized destination selection]
 S --> R[Runtime with actual manifest]
 R --> V[Matching scoped reader]
 C[Current capability envelope] --> F[Storage-off projection]
```

## Steps
1. Align the exact current stage-1 capability contract; preserve separate historical review source.
2. Bind metadata RPC selection to the current route. Keep recovery and payment outside ordinary transport.
3. Expose immutable nonsecret runtime manifest and verify it against selection in the injected-port assembly. Do not create a concrete live configuration or resolve credentials.
4. Propagate deadline to initial and repeated verification and preserve safe known application errors through existing allowlist.
5. Align the frontend multipart schema/defaults independently; no feature activation or route allowance changes.
6. Reconcile actual canonical database schema dependencies, unfinished provider/metadata and recovery ports, then finish remaining UI integration. Consolidated testing follows product implementation.

## UI and limitations
Use existing components and user guide; no new UI, filename disclosure or manual change. No test, CI, build, deployment, database migration or provider I/O initiated. This is an inactive assembly for injected ports, not live binding construction or evidence of end-to-end operation. Request cancellation cannot prove remote work termination; the actual ledger/permissions and provider reader binding remain unverified. The previous compatibility capability flags remain unchanged in the active app.
