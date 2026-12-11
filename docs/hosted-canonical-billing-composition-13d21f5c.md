# 13D21F.5C — inactive canonical composition wiring

## Goals and decisions
Compose F.5A routing and F.5B configuration with the existing F.3 user and F.4 provider factories. Prepare an unmounted wrapper around the existing canonical dispatch, not a second production Worker. Keep the actual production and compatibility entrypoints, capability contract, existing storage and identity paths, UI and user manual unchanged. No provider operations, production bindings, database grants or migrations.

## Specific cause and before/after
Previously the binding parser and namespace selector were independent candidates. No common composition established when both factories initialize, how transports are separated, or how existing request context is retained. Now a small orchestration helper lazily attempts construction once on the first exact canonical billing route. Both factories must construct successfully before either dispatch is published; invalid configuration or initialization failure closes both lanes without retry or fallback. The real-factory adapter is separate from the orchestration helper so its selection policy can be tested with synthetic ports.

## Architecture
```mermaid
flowchart TD
 R[Incoming request] --> C[Unmounted canonical composition]
 C -->|unrelated or exact legacy path| B[Existing canonical dispatcher with request bindings and context]
 C -->|reserved billing path| G[Exact path and API origin checks]
 G -->|unknown or foreign| X[Closed response]
 G -->|exact| I[Shared release decision and lazy binding validation]
 I -->|off or failed| X
 I -->|both factories constructed| S[Canonical billing selector]
 S --> U[User billing factory]
 S --> P[Provider webhook factory]
```

## General and specific logic
- Share namespace ownership predicate; preserve the exact legacy billing and custom-quote paths through the existing dispatcher. Nonbilling requests preserve original Request, request bindings and context; they do not trigger billing initialization.
- Foreign origins and malformed reserved paths are closed before reading billing configuration. Capture the initial release decision; a composition constructed with release off cannot be enabled by later mutation. The environment is trusted static deployment configuration, not a request-level switch.
- Validate both binding projections and four server-owned transport functions. User factory receives identity, user RPC and provider HTTP ports; provider factory receives only its RPC port. Passing different ports does not itself prove physical transport or deployment isolation.
- Publish both lane dispatchers together. A failed initialization remains unavailable for the lifetime of that candidate instance; unrelated traffic remains usable. Request-time lane errors never fall back to another lane or base. No change to raw body or selected edge policy.
- The wrapper imports the real factories but no production entrypoint imports this wrapper. Existing capability output is not projected or changed. F.6 must coordinate contract/UI changes; no user-facing change in F.5C.

## Verification
At source head 11f86d42139d51fc8eedfb1374873d74aae03ba7, executed six orchestration tests in a local isolated Node 22.16.0 type-stripping harness: six passed, zero failed/skipped/cancelled. Exact Git blob matches for composition 83e9dcec73e7de7b67d899e569c0ae1e36e991d9, boundary 8be3b999bdd54e12241bb75e57a7cfa48c51f581, binding validator f8f9ce7240586e18dd31b7dcbd6f80e3e124686e, release policy 5f94fbbea8feeeff9520a4100c9c68f2b539469e, API config c8349166410362898ee35ed39ce2cbe7c332c981, billing routes beca9cea378576b6dfb8afa94b38771c72e85d62, synthetic fixture 154102b76ebb57f85217f4eb9a5d6944832cf930 and orchestration tests 1105d495f3c5b5e1254a8e1c60b3aaf4fc1a0bef. The harness substitutes the exact API_ORIGIN and PAYMENT_WEBHOOK_PATH constants and copies only the required group/data/planning review exports; the orchestration factories and network ports are synthetic. This does not validate the real factory imports or complete canonical Worker. Two additional real-factory smoke tests are committed but not executed locally. The 25 earlier focused tests were not rerun in this checkpoint. GitHub DNS resolution failed for local clone; local Node is below repository minimum and PostgreSQL server executables unavailable. No workflow-dispatch run returned for previous checkpoint. Verified production entrypoint, compatibility entrypoint and capability-contract blobs unchanged from d6a57aa12f7da49976b7dd761f4d32adaceca75c.

## Next implementation steps
1. Obtain full backend/Workers CI, execute the real-factory smoke tests and F.4/F.4.1 disposable SQL suite. Resolve failures; verify provider evidence/recovery and isolated settlement before activation.
2. F.6 prepare inactive frontend contract/DTO and route integration against existing Capacity & Billing UI, keeping checkout capability off and preserving existing behavior. Review legacy billing availability and ownership before altering UI or manual.
3. F.7 coordinated acceptance, including actual canonical route precedence, capability agreement, isolation and rollback. Production mounting, live credential provisioning, database grants and deployment remain separate review decisions; none performed here.
