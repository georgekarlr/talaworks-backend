# Deployment environment and secure credential issuance checkpoint

Status: blocked on an authorized backend host, verified recovery point and secure operator credential delivery. This is a production deployment preparation, not a separate test database or deployment.

## Observed and decision

Read-only hosting discovery on 2026-12-04: existing Cloudflare Pages project talaworks has successful production deployment, main branch, public custom domain; automatic production deployments currently enabled (older documentation says disabled). Only configuration variable names were inspected, no values. No TalaWorks-named Worker in returned list, no Cloudflare Tunnels, Containers listing denied (401). No verified Node.js backend origin or secret store/mount for the restricted runtime. Database project healthy, 44 migrations, all 23 DB gates off, 2 dormant identities, 0 enabled logins, 0 multipart sessions/parts. The available project metadata does not establish a recoverable backup. Do not infer lack of backups. No external service created or modified.

The existing server uses Node HTTP, native filesystem credential checks, direct verified PostgreSQL TLS and explicit operator CLI. The historical scanner is superseded by the storage-only design and is NOT a deployment requirement. Ordinary Workers use a request model and virtual filesystem; do not assume the existing Linux file mounts, TLS connection semantics, process limits and operator execution are compatible without a reviewed port. Preserve existing Pages deployment. A Linux Node host is a candidate compatible path (existing VPS or authorized container/VM); no provider, region, billing plan or host purchase selected. No Supabase self-host migration proposed.

## Before and after

Before: verifier runs as a CLI with protected files; no authorized host or unit templates. After: separate manually invoked API/cleanup TLS probe systemd templates, each with its own non-root account, read-only credential mount and fixed CLI, without starting HTTP, contacting providers or changing gates. These templates are not installed or executed.

## Architecture

```
Existing Pages frontend (unchanged)
    -> future reviewed same-origin API routing (not configured)
Authorized Linux backend host (candidate; not provisioned)
    operator approval + root-managed secret delivery
       -> API probe account   -> API password + CA   -> read-only direct TLS
       -> worker probe account -> cleanup password + CA -> read-only direct TLS
                                  -> existing Supabase production (all gates off)
No public probe endpoint, background job, service auto-start or provider access.
```

## Implementation and operator sequence

1. Confirm the actual backend host, its operator ownership, supported Linux/systemd version, Node >=22.18.0 (reviewed executable at /usr/bin/node), direct connectivity to the correct Supabase project and a verified recovery point. Install reviewed immutable code at /opt/talaworks-backend and locked dependencies using the existing runbook. Do not treat the repository path conventions as an approved host selection.
2. Prepare two dedicated unprivileged system accounts and root-controlled, non-overlapping credential source directories. Use a reviewed secret manager or operator-managed protected mount. Do not store real password/CA contents in Git, Pages, CI, terminal arguments, logs or chat. Passwords must be independent; trusted CA must be obtained from the exact project's connection settings. All secrets stay outside the source tree.
3. The two candidate units in ops/systemd use LoadCredential to copy only their matching password and CA to a per-service read-only credential directory, mapped via %d. Source directories root-only; validate runtime credential mode and service identity with the existing protected-file reader on the chosen host. Keep separate root-owned probe-api.env and probe-cleanup.env files containing only the privately supplied SUPABASE_URL and TALAWORKS_RESTRICTED_TLS_PROBE_REVIEWED=true after review. No flags enabled, other environment variables, storage keys or user data. Environment files are trusted operator configuration; they must not override credential paths. No actual env/credential files are supplied.
4. Separately obtain operator approval, verify recovery/revocation procedure, securely assign passwords to staged database identities and enable LOGIN only for connection-only verification (all DB gates independently verified false before/after). Use secure administrator provisioning channel; do not pass secrets via SQL migration histories. No login is enabled by these templates. Do not create synthetic production data.
5. On the authorized host review units and check systemd syntax, ownership, executable/version, file permissions and network/CA before installation. Manually run one probe at a time using systemctl start talaworks-api-tls-probe.service or talaworks-cleanup-tls-probe.service, inspect only fixed redacted result and exit status. No Install section and Restart=no; never enable, schedule or start automatically. Confirm no runtime processes or connection leaks. Treat timeout/denial as unconfirmed. Systemd configuration and actual credential mounts must be verified on the target; static source checks do not prove actual TLS success.
6. If verification fails, leave application gates off, close pools, disable affected login and rotate/revoke through authorized operator; inspect existing sessions because NOLOGIN does not end them. Do not drop shared roles. Actual production service installation, edge routing, provider validation and feature activation require later evidence.

## References
- Existing credential runbook: d2-restricted-credential-preparation.md
- systemd credential semantics: https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html
- Workers HTTP adaptation: https://developers.cloudflare.com/workers/runtime-apis/nodejs/http/
- Workers virtual filesystem: https://developers.cloudflare.com/workers/runtime-apis/nodejs/fs/

No UI or user manual change. The private frontend plan is not updated in this increment because automatic Pages production deployments were observed enabled; this backend record is authoritative for the checkpoint until reviewed documentation synchronization. No DNS, Pages, Workers, billing, Supabase changes, credentials, host installation, live connections or feature activation.
