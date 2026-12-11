export interface PricingInput {
  baseMinor: number;
  additionalMemberMinor: number;
  billableMembers: number;
  includedMembers?: number;
  recurringAddonsMinor?: number;
}

function nonnegativeInteger(value: number, name: string): number {
  if (!Number.isSafeInteger(value) || value < 0) {
    throw new RangeError(name + ' must be a nonnegative safe integer');
  }
  return value;
}

// All monetary amounts are integer minor units in one configured currency.
// This is an estimate, not an invoice or a payment authorization.
export function estimateMonthlySubscription(input: PricingInput) {
  const baseMinor = nonnegativeInteger(input.baseMinor, 'baseMinor');
  const rate = nonnegativeInteger(input.additionalMemberMinor, 'additionalMemberMinor');
  const billableMembers = nonnegativeInteger(input.billableMembers, 'billableMembers');
  const includedMembers = nonnegativeInteger(input.includedMembers ?? 1, 'includedMembers');
  const recurringAddonsMinor = nonnegativeInteger(input.recurringAddonsMinor ?? 0, 'recurringAddonsMinor');
  const additionalMembers = Math.max(0, billableMembers - includedMembers);
  const additionalMinor = nonnegativeInteger(additionalMembers * rate, 'additionalMinor');
  const totalMinor = nonnegativeInteger(baseMinor + additionalMinor + recurringAddonsMinor, 'totalMinor');
  return { baseMinor, rate, billableMembers, includedMembers, additionalMembers, additionalMinor, recurringAddonsMinor, totalMinor };
}

// Standard organization estimate in USD cents. Keep the existing generic
// estimate reusable for custom contracts and other currencies.
import { organizationDatabasePlan } from './database-capacity.ts';

export function estimateOrganizationSubscription(
  input: PricingInput & { additionalDatabaseGb?: number }
) {
  const database = organizationDatabasePlan(input.additionalDatabaseGb ?? 0);
  const subscription = estimateMonthlySubscription({
    ...input,
    recurringAddonsMinor: nonnegativeInteger(
      (input.recurringAddonsMinor ?? 0) + database.monthlyExtensionCents,
      'recurringAddonsMinor'
    ),
  });
  return { ...subscription, database };
}
