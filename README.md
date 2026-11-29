# TalaWorks Backend

Backend foundation for an infrastructure-independent digital workplace.

## Run locally

Requires Node.js 22.18+ (or a supported newer release). No external dependencies are needed for this foundation.

```sh
npm start
npm test
```

The development server binds to 127.0.0.1:8080 by default. Set HOST and PORT in your environment to override them. The sample environment file is documentation; it is not loaded automatically.

| Method | Route | Behavior |
|---|---|---|
| GET | /health or /api/v1/health | Process health |
| GET | /ready | Returns 503 until production dependencies are implemented |

All other routes are unavailable. The internal pricing estimator uses integer minor currency units: base fee + additional member quantity times unit rate + recurring add-ons. No fixed seat packages or real charges are implemented.

## Scope

The planned modular API handles organizational operations, authentication, official transactions and licensing. Document editing remains client-side; permanent customer files belong in customer-owned storage. PostgreSQL/Supabase and optional organization-owned deployments are planned, not connected.

See [architecture and implementation plan](docs/architecture.md).

## Status and safety

Foundation only. No production authentication, billing, database, storage connections, synchronization or deployment is enabled. Do not use with real organizational records until integration and security testing are complete. Do not commit credentials or customer data.
