# Direct request scope and recovery source — stage-1

## Goals and decisions
Consolidate exact storage route classification, request-scoped destination selection and isolated operator recovery without mounting routes or contacting a database/provider. Preserve the real-user model and existing UI. No payment implementation or credentials. No intermediate tests.

## Cause and before/after
The previous 24-operation domain contract had no authoritative group/submission destination lookup. The historical later draft selected server-held provider configuration directly and mixed storage recovery SQL with payment ingress. This increment adds the 25th ordinary fixed wrapper contract, a descriptor-only selector and separate two-operation recovery inventory. The recovery SQL extraction retains the original inactive guard and storage-only definitions; no payment definitions copied. An injected operator coordinator allows a single open/inspect/observe sequence for an existing approved job, retaining held state on positive observation. It never infers absence, retries, publishes or releases capacity.

## Architecture
```mermaid
flowchart LR
 R[Exact storage route] --> S[Fixed scope RPC]
 S --> M[Authorized nonsecret destination subset]
 M --> T[Future request-scoped runtime]
 O[Approved operator job] --> C[Private recovery coordinator]
 C --> I[Injected read-only inspection]
 I --> H[Positive evidence only / held]
```

## Specific logic and sequence
1. Preserve the original closed delegation and destination scope SQL and exact route inventory.
2. Add the 25th operation to the shared user transport, validate scope arguments and match authoritative descriptor rows to the pinned catalog. The selector takes a trusted API origin and request-bound resolver; it does not authenticate the request itself or grant access. Page query value validation belongs to future edge normalization.
3. Separate two recovery proof operations from ordinary storage admission. Preserve storage-only historical SQL with closed external ACLs. Implement request-local positive observation coordination through injected operator ports, with rechecked actor/session, scope, expiry and evidence binding.
4. Next consolidate distributed admission, trusted route normalization, credential-free runtime selection, verified download handoff and private read-only provider inspection/approved operator port implementation. No live grant/secret changes. Historical role/catalog prerequisites, scope selection for disabled destinations and expired recovery jobs remain unresolved.
5. Complete implementation, then final consolidated verification.

## UI and manual
No UI or manual change. Existing attachment and output pages remain the design; internal provider identifiers never belong in user-visible data.

## Limitations
No build, tests, migrations, live provider activity or deployment initiated. The extracted historical SQL still requires reconciliation with the actual schema and user-session architecture. The selector is unregistered and the operator coordinator has no concrete serving or provider transport. Ordinary storage admission does not authorize recovery. No claim of live capacity, recovery or storage availability.
