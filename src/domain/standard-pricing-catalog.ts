// Versioned public list pricing. This is a read-only estimate catalog,
// never an invoice, a payer contract, an entitlement or activation signal.
import {DATABASE_BYTES_PER_GB,INCLUDED_ORGANIZATION_DATABASE_GB,DATABASE_CENTS_PER_GB_MONTHLY,MAX_ADDITIONAL_DATABASE_GB,organizationDatabasePlan} from './database-capacity.ts';
import {estimateMonthlySubscription} from './pricing.ts';

export const STANDARD_PRICING_CATALOG=Object.freeze({
 pricingVersion:'2026.12-standard-v1',
 currency:'USD' as const,
 status:'preview-only' as const,
 personalMonthlyCents:0,
 organizationBaseMonthlyCents:2900,
 includedMembers:1,
 additionalMemberMonthlyCents:100,
 includedDatabaseGb:INCLUDED_ORGANIZATION_DATABASE_GB,
 databaseCentsPerGbMonthly:DATABASE_CENTS_PER_GB_MONTHLY,
 databaseBytesPerGb:DATABASE_BYTES_PER_GB,
 managedStorageCentsPerTbMonthly:1000,
 managedStorageBytesPerTb:1_000_000_000_000,
 maxAdditionalDatabaseGb:MAX_ADDITIONAL_DATABASE_GB,
 maxManagedStorageTb:100_000,
 maxBillableMembers:1_000_000_000,
 annualBillingMonths:12,
 checkoutAvailable:false as const,
 entitlementGranted:false as const,
});

export function estimateStandardOrganization(input:Readonly<{billableMembers:number;additionalDatabaseGb:number;managedStorageTb:number;interval:'monthly'|'annual'}>){
 const c=STANDARD_PRICING_CATALOG;
 if(!Number.isSafeInteger(input.billableMembers)||input.billableMembers<1||input.billableMembers>c.maxBillableMembers||
 !Number.isSafeInteger(input.managedStorageTb)||input.managedStorageTb<0||input.managedStorageTb>c.maxManagedStorageTb||
 (input.interval!=='monthly'&&input.interval!=='annual'))throw new RangeError('Invalid standard pricing estimate');
 const db=organizationDatabasePlan(input.additionalDatabaseGb);
 const storageMonthlyCents=input.managedStorageTb*c.managedStorageCentsPerTbMonthly;
 const software=estimateMonthlySubscription({baseMinor:c.organizationBaseMonthlyCents,additionalMemberMinor:c.additionalMemberMonthlyCents,billableMembers:input.billableMembers,includedMembers:c.includedMembers});
 const monthlyTotalCents=software.totalMinor+db.monthlyExtensionCents+storageMonthlyCents;
 const intervalTotalCents=monthlyTotalCents*(input.interval==='annual'?c.annualBillingMonths:1);
 if(!Number.isSafeInteger(monthlyTotalCents)||!Number.isSafeInteger(intervalTotalCents))throw new RangeError('Estimate overflow');
 return Object.freeze({pricingVersion:c.pricingVersion,currency:c.currency,status:c.status,interval:input.interval,baseMonthlyCents:software.baseMinor,additionalMembersMonthlyCents:software.additionalMinor,databaseMonthlyCents:db.monthlyExtensionCents,managedStorageMonthlyCents:storageMonthlyCents,monthlyTotalCents,intervalTotalCents,includedDatabaseGb:db.includedGb,totalDatabaseGb:db.totalGb});
}
