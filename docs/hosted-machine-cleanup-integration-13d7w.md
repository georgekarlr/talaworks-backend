# 13D7W — private distributed cleanup integration

2026-12-09. Predecessor 13D7V 575dbe9680beb152b359f51fbe56d201593ecf11. Source-only implementation on api-first-workers-plan. Existing production target; no CI, tests, builds or live verification in this increment.

## Goals, decisions and before/after

Before: cleanup runtime was separate but not integrated with the distributed lease/broker path. After: dedicated private cleanup invocation factory, cleanup-only admission lifecycle and cleanup-specific broker scope; reuse existing canonical removal and multipart recovery, with no public endpoint, sweep, scheduler, new dependency or automatic retry.

## General and specific logic

- Shared admission implementation retains acquire/begin/settle/uncertain transitions. Ordinary storage factory still accepts only read/write; cleanup factory fixes the cleanup lane. Exact actor and session continuity and independent settlement remain mandatory.
- Private operator authorization resolves one persisted approved job by opaque identifier. Pin operator principal/session, exact cleanup kind and target. Re-resolve during admission. Require durable one-time binding of job and active lease before starting the broker. The authorization port must authenticate the actual private caller, reject replay/stale/overlapping jobs and retain the binding for independent evidence. No real operator authorization or durable job registry is implemented or provisioned here.
- Cleanup-only broker factory uses the existing durable execution orchestration with fixed cleanup scope, null method/path and keyed digest over the job ID, kind, target and lease. The ordinary transfer broker still refuses cleanup. Use independently provisioned purpose-specific ports and keys; no shared credentials or arbitrary target selection. Operator actor owns admission; cleanup machine subject independently owns cleanup RPC authorization. The transport/verifier must resolve and enforce the durable job binding.
- Existing cleanup runtime remains responsible for destination fingerprint, canonical target and physical generation, verified absence, and exact cleanup/recovery receipts. Invoke one applicant, output or multipart operation only. Return redacted outcome after independent broker certification and outer settlement, not physical identifiers or canonical receipt. Multipart partial progress does not trigger another invocation or automatic capacity release.
- Missing acknowledgments and failure retain uncertain/quarantined work. No reset, retry, bypass or direct raw fetch. No cleanup call executed in this increment.
- Correct a specific scope comparison defect found during source integration: the ledger canonicalizes key order, but broker compared scopes using serialized insertion order. Compare exact keys and field values instead; no change to ledger schema or transfer intent digest. No regression run.
- Actual private transport, independent rollback witness, operator authorization, durable job binding and provider cessation remain hard prerequisites. A local guard, separate credentials or successful cleanup result is not proof against delayed remote execution.

## Architecture

```mermaid
flowchart TD
 O[Private operator invocation] --> J[Approved exact job resolver]
 J --> A[Cleanup admission lane]
 A --> B[Durable job and lease binding]
 B --> E[Cleanup-only execution broker]
 E --> C[Independent cleanup machine runtime]
 C --> P[Canonical cleanup RPC and private storage]
 E --> F[Close gate and freeze ledger]
 F --> V[Independent evidence]
 V --> A
```

## Cause and solution

The original lifecycle excludes cleanup by design and the transfer broker requires a public storage route. Do not let ordinary callers choose the cleanup lane. Extract shared lifecycle internals with purpose-specific factories and add a distinct cleanup broker factory. Keep the cleanup entrypoint private and require authorization by durable job rather than accepting a reservation or object identifier as authority.

## Implementation sequence

1. Extend shared lifecycle and broker internals with separate cleanup-only exports; correct scope comparison (this increment).
2. Compose the existing cleanup runtime with private authorization, exact job binding and independent admission/broker settlement (this increment).
3. Complete remaining storage route classification, including local mutations; preserve existing external route and capability contract.
4. Implement enforceable hosted transport, private operator/job registry, independent witness and real proof adapters. No serving registration until authorization and recovery prerequisites are satisfied.
5. Finish product in existing production target, defer testing as requested. Existing UI design, hidden filenames and manual unchanged; update manual only if actual user-facing workflow changes.

Source untested. No deployment, migration, real credentials, infrastructure, provider mutation or feature activation. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
