import test from 'node:test';
import assert from 'node:assert/strict';
import { estimateMonthlySubscription } from '../src/domain/pricing.ts';

const base = { baseMinor: 1000, additionalMemberMinor: 100 };
test('first member is included', () => {
  assert.equal(estimateMonthlySubscription({ ...base, billableMembers: 1 }).totalMinor, 1000);
});
test('each additional member adds exactly the unit rate without a seat package', () => {
  for (const count of [2, 20, 21, 75, 250, 1000]) {
    assert.equal(estimateMonthlySubscription({ ...base, billableMembers: count }).totalMinor, 1000 + (count - 1) * 100);
  }
});
test('zero members never creates a negative charge; add-ons are included', () => {
  assert.equal(estimateMonthlySubscription({ ...base, billableMembers: 0, recurringAddonsMinor: 500 }).totalMinor, 1500);
});
test('invalid values and overflow fail closed', () => {
  for (const count of [-1, 1.5, NaN, Infinity, Number.MAX_SAFE_INTEGER]) {
    assert.throws(() => estimateMonthlySubscription({ ...base, billableMembers: count }), RangeError);
  }
  assert.throws(() => estimateMonthlySubscription({ ...base, baseMinor: -1, billableMembers: 1 }), RangeError);
});
