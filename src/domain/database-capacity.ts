// Organization logical database capacity. Decimal GB, USD minor units.
// Pure rules shared by future authoritative billing/transaction adapters.
// No entitlement is granted by calling these functions.
export const DATABASE_BYTES_PER_GB = 1_000_000_000;
export const INCLUDED_ORGANIZATION_DATABASE_GB = 1;
export const DATABASE_CENTS_PER_GB_MONTHLY = 100;
export const MAX_ADDITIONAL_DATABASE_GB = 100_000;

function whole(value: number, field: string): number {
  if (!Number.isSafeInteger(value) || value < 0) throw new RangeError('Invalid ' + field);
  return value;
}

export function organizationDatabasePlan(additionalGb: number) {
  const extra = whole(additionalGb, 'additionalGb');
  if (extra > MAX_ADDITIONAL_DATABASE_GB) throw new RangeError('Database estimate exceeds supported bound');
  return Object.freeze({
    includedGb: INCLUDED_ORGANIZATION_DATABASE_GB,
    additionalGb: extra,
    totalGb: INCLUDED_ORGANIZATION_DATABASE_GB + extra,
    limitBytes: (INCLUDED_ORGANIZATION_DATABASE_GB + extra) * DATABASE_BYTES_PER_GB,
    monthlyExtensionCents: extra * DATABASE_CENTS_PER_GB_MONTHLY,
  });
}

// The caller must supply authoritative metered bytes and server-confirmed
// entitlement, not the requested checkout quantity or frontend estimate.
// An admitted write must hold the organization's quota row lock until its
// actual byte delta and usage update commit together.
export function evaluateDatabaseCapacity(input: Readonly<{
  limitBytes: number;
  usedBytes: number;
  reservedBytes: number;
  requestedBytes: number;
}>) {
  const limit = whole(input.limitBytes, 'limitBytes');
  const used = whole(input.usedBytes, 'usedBytes');
  const reserved = whole(input.reservedBytes, 'reservedBytes');
  const requested = whole(input.requestedBytes, 'requestedBytes');
  const charged = whole(used + reserved, 'chargedBytes');
  const availableBytes = Math.max(0, limit - charged);
  return Object.freeze({
    limitBytes: limit, usedBytes: used, reservedBytes: reserved, availableBytes,
    allowed: requested === 0 || requested <= availableBytes,
    atLimit: charged >= limit,
    usagePct: limit === 0 ? null : Math.min(100, charged / limit * 100),
  });
}
