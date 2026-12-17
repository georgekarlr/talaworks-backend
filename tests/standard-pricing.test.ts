import {test} from 'node:test';
import assert from 'node:assert/strict';
import {estimateMonthlySubscription} from '../src/domain/pricing.ts';
import {organizationDatabasePlan} from '../src/domain/database-capacity.ts';
import {standardPricing as catalog} from '../src/domain/standard-pricing.ts';

test('standard catalog and quota use the same decimal allowance and rates', () => {
  const plan = organizationDatabasePlan(5);
  assert.equal(plan.limitBytes, (catalog.includedDatabaseGb + 5) * catalog.databaseBytesPerGb);
  assert.equal(plan.monthlyExtensionCents, 5 * catalog.databaseCentsPerGbMonthly);
  const estimate = estimateMonthlySubscription({
    baseMinor: catalog.organizationBaseMonthlyCents,
    billableMembers: 10, includedMembers: catalog.includedMembers,
    additionalMemberMinor: catalog.additionalMemberMonthlyCents,
    recurringAddonsMinor: plan.monthlyExtensionCents + catalog.managedStorageCentsPerTbMonthly,
  });
  assert.equal(estimate.totalMinor, 5300);
  assert.equal(estimate.totalMinor * catalog.annualBillingMonths, 63600);
  assert.ok(Object.isFrozen(catalog));
  assert.equal(catalog.checkoutAvailable, false);
  assert.equal(catalog.entitlementGranted, false);
});
