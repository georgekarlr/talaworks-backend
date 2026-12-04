# Credential-free production host readiness candidate

## Goal and boundaries
Validate the intended authorized Linux host can run the exact backend checkout and locked dependencies before any real secret issuance. No live backend host has been identified. The new manual service runs a local health-only process with no gateway, no Auth credentials, no PostgreSQL connection, no provider configuration and no operational application routes. It is not a deployed production API or proof of production readiness. No separate database environment is needed.

Before: only restricted TLS probe service templates, which require credentials and an approved host. After: a separate local smoke-check service can demonstrate process startup, liveness and expected unavailability without credentials. Existing API/worker runtime stays unchanged. No frontend design or manual change.

Architecture:
```
Authorized host (not identified)
  immutable reviewed source + locked Node dependencies
    -> manual health-only service (separate entrypoint, empty environment)
       -> loopback 127.0.0.1:8080
       -> /health = 200; /ready, Auth, capabilities, multipart = 503
    -> separate restricted TLS probes only after operator approval
No external routing, live DB/provider calls or feature activation.
```

## Host and recovery checklist (operator, before installation)
1. Confirm authorized backend host ownership, Linux/systemd support, unprivileged API/cleanup accounts, Node >=22.18.0, trusted immutable source and dependency installation per credential runbook. No purchase, new paid service or region decision is implied. The current database is in ap-northeast-1; select hosting/network only after reviewing actual direct TLS reachability, cost and provider terms.
2. Independently inspect the correct project's Database > Backups page in Supabase and document an available backup or PITR point, retention, timestamp, restore scope, authorized operator and recovery procedure. A healthy project is not recovery evidence. Never restore over live production just to test. Database recovery alone is not a guarantee that independent object storage is recoverable or consistent; separately review object recovery and application ledger reconciliation. Keep the recovery record outside public Git if it contains private operational details. No recovery verified by this increment.
3. Review the candidate unit on the authorized host with systemd-analyze verify and verify the kernel supports its IP restrictions (systemd IPAddressAllow/Deny may not be enforced on unsupported kernels). Confirm port 8080 is unused; do not stop an existing service to free it. Keep public routing and firewall ingress closed. This service has no EnvironmentFile or credentials and explicitly clears the executable environment; it cannot construct the production runtime. Install only the reviewed candidate as a manual unit; do not enable it on boot.
4. Start the health-only service manually. Startup postcheck verifies local liveness and expected unavailable routes; fixed redacted logs only. Confirm the process binds solely to IPv4 loopback and no outbound connections are made; stop the service after verification. Do not point Pages/DNS/proxy at it. If any expected denial fails or port conflicts, stop and investigate. No replacement of the operational entrypoint or runtime environment.
5. Only after actual authorized host, direct networking, recovery and secret delivery are confirmed, proceed with separate restricted TLS probes using reviewed credentials and all DB gates off. Real API installation, edge routing, provider verification and feature activation are separate.

References: https://supabase.com/docs/guides/platform/backups ; https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control ; existing d2-deployment-environment.md and d2-restricted-credential-preparation.md.

Actual host, backup, systemd enforcement, installation and live TLS remain unverified. No infrastructure, credentials, DNS, deployment or application permissions changed.
