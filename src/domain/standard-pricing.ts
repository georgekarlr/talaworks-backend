import {
  DATABASE_BYTES_PER_GB, DATABASE_CENTS_PER_GB_MONTHLY,
  INCLUDED_ORGANIZATION_DATABASE_GB, MAX_ADDITIONAL_DATABASE_GB,
} from './database-capacity.ts';

// A public list-price snapshot. Contract pricing and actual usage stay private.
export const standardPricing = Object.freeze({
  pricingVersion: '2026.12-standard-v1',
  currency: 'USD',
  status: 'preview-only',
  personalMonthlyCents: 0,
  organizationBaseMonthlyCents: 2900,
  includedMembers: 1,
  additionalMemberMonthlyCents: 100,
  includedDatabaseGb: INCLUDED_ORGANIZATION_DATABASE_GB,
  databaseCentsPerGbMonthly: DATABASE_CENTS_PER_GB_MONTHLY,
  databaseBytesPerGb: DATABASE_BYTES_PER_GB,
  managedStorageCentsPerTbMonthly: 1000,
  managedStorageBytesPerTb: 1_000_000_000_000,
  maxAdditionalDatabaseGb: MAX_ADDITIONAL_DATABASE_GB,
  maxManagedStorageTb: 100_000,
  maxBillableMembers: 1_000_000_000,
  annualBillingMonths: 12,
  checkoutAvailable: false,
  entitlementGranted: false,
} as const);
