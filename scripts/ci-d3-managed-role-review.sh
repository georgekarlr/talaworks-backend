#!/usr/bin/env bash
# Development-branch CI: build a disposable runtime, then execute with no network.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/context"
# Do not send the checkout, credentials, or build secrets to the image build.
docker build --pull --iidfile "$work/image-id" --file - "$work/context" <<'DOCKERFILE'
FROM debian:trixie-slim
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends python3 postgresql-17 \
    && rm -rf /var/lib/apt/lists/*
DOCKERFILE
node_bin=$(readlink -f "$(command -v node)")
[[ -f "$node_bin" && -x "$node_bin" && -d "$root/node_modules/pg" ]]
image=$(cat "$work/image-id")
[[ "$image" =~ ^sha256:[a-f0-9]{64}$ ]]
printf 'Disposable runtime image: %s\n' "$image"
# Only the source checkout is mounted; no Docker socket, production secrets,
# host service sockets or writable repository. The Python harness itself
# requires a non-root user, a private scratch cluster, and loopback-only networking.
docker run --rm --network none --user postgres --read-only \
  --cap-drop ALL --security-opt no-new-privileges=true \
  --pids-limit 128 --memory 1g --cpus 2 \
  --tmpfs /tmp:rw,exec,nosuid,nodev,size=512m,mode=1777 \
  --mount "type=bind,src=$node_bin,dst=/usr/local/bin/node,readonly" \
  --mount "type=bind,src=$root,dst=/review,readonly" \
  --workdir /review --entrypoint /bin/sh "$image" -ec '
    /usr/lib/postgresql/17/bin/postgres --version
    python3 --version
    dpkg-query -W postgresql-17 python3
    echo "=== TypeScript syntax preflight (no execution) ==="
    /usr/local/bin/node --experimental-strip-types --check scripts/review-standard-billing-driver.ts
    /usr/local/bin/node --experimental-strip-types --check src/http/billing-review-fixture-adapter.ts
    echo "=== Python harness regression tests (mocked database commands) ==="
    python3 -B -m unittest discover -s tests -p "test_d3*.py" -v
    echo "=== Actual PostgreSQL 17 role-creation experiment ==="
    python3 -B scripts/review-d3-disposable-postgres.py --review-role-creation --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed managed foundation SQL source preflight ==="
    python3 -B scripts/review-d3-managed-foundation.py --check
    echo "=== Actual PostgreSQL 17 managed foundation checkpoint ==="
    python3 -B scripts/review-d3-managed-foundation.py --run --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed managed extension SQL source preflight ==="
    python3 -B scripts/review-d3-managed-foundation.py --check --extended
    echo "=== Actual PostgreSQL 17 managed extension through 13D10G ==="
    python3 -B scripts/review-d3-managed-foundation.py --run --extended --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed managed ledger SQL source preflight ==="
    python3 -B scripts/review-d3-managed-foundation.py --check --ledger
    echo "=== Actual PostgreSQL 17 managed ledger through 13D10L ==="
    python3 -B scripts/review-d3-managed-foundation.py --run --ledger --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed commercial foundation source preflight ==="
    python3 -B scripts/review-standard-billing-foundation.py --check
    echo "=== Actual PostgreSQL 17 private billing review and synthetic rollback ==="
    python3 -B scripts/review-standard-billing-foundation.py --run --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed private payer and quote source preflight ==="
    python3 -B scripts/review-standard-billing-foundation.py --check --payer
    echo "=== Actual PostgreSQL 17 private payer and quote regression ==="
    python3 -B scripts/review-standard-billing-foundation.py --run --payer --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed billing concurrency source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check
    echo "=== Actual PostgreSQL 17 parallel billing transaction review ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed payer revocation race source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --revocation
    echo "=== Actual PostgreSQL 17 overlapping payer revocation review ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --revocation --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed private billing boundary source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --boundary
    echo "=== Actual PostgreSQL 17 rollback-only restricted billing boundary ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --boundary --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed native driver source preflight ==="
    /usr/local/bin/node --version
    python3 -B scripts/review-standard-billing-concurrency.py --check --driver
    echo "=== Actual PostgreSQL 17 connected billing driver review ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --driver --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed session fence and reverse revocation source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --authorization
    echo "=== Actual PostgreSQL 17 connected authorization races ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --authorization --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed staff scope and read-only recovery source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --staff-recovery
    echo "=== Actual PG17 staff grant concurrency, invoice session deletion and recovery ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --staff-recovery --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed membership and group eligibility preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --eligibility
    echo "=== Actual PG17 staff removal, replacement, membership and group races ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --eligibility --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed identity eligibility source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --identity-eligibility
    echo "=== Actual PG17 principal lock and Auth eligibility races ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --identity-eligibility --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed allocation consistency preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --allocation-review
    echo "=== Actual PG17 allocation insertion race and immutability ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --allocation-review --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed durable journal source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --journal-review
    echo "=== Actual PG17 durable reservation and historical recovery ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --journal-review --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed reservation enforcement source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --journal-enforcement
    echo "=== Actual PG17 exact reservation enforcement and denial of unbound writes ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --journal-enforcement --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed invoice journal source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --invoice-journal
    echo "=== Actual PG17 exact nonpayable invoice reservation handoff ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --invoice-journal --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed completed-cycle closure source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --cycle-closure
    echo "=== Actual PG17 immutable review cycle closure ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --cycle-closure --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed successor cycle source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --successor-cycle
    echo "=== Actual PG17 separate successor quotation review ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --successor-cycle --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed successor invoice source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --successor-invoice
    echo "=== Actual PG17 separate successor invoice review ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --successor-invoice --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed successor closure source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --successor-closure
    echo "=== Actual PG17 terminal successor closure review ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --successor-closure --pg-bin /usr/lib/postgresql/17/bin
    echo "=== Fixed successor discovery source preflight ==="
    python3 -B scripts/review-standard-billing-concurrency.py --check --successor-discovery
    echo "=== Actual PG17 authorized successor discovery review ==="
    python3 -B scripts/review-standard-billing-concurrency.py --run --successor-discovery --pg-bin /usr/lib/postgresql/17/bin
  '
