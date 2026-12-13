import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import type {AddressInfo} from 'node:net';
import {STANDARD_PRICING_CATALOG as c,estimateStandardOrganization} from '../src/domain/standard-pricing-catalog.ts';
import {organizationDatabasePlan} from '../src/domain/database-capacity.ts';
import {createApp} from '../src/http/app.ts';

test('standard pricing reuses the existing decimal database plan and keeps checkout closed',()=>{
 assert.equal(c.includedDatabaseGb,organizationDatabasePlan(0).includedGb);
 assert.equal(c.databaseCentsPerGbMonthly,organizationDatabasePlan(1).monthlyExtensionCents);
 assert.equal(c.databaseBytesPerGb,1_000_000_000);
 assert.equal(c.managedStorageBytesPerTb,1_000_000_000_000);
 assert.equal(c.status,'preview-only');
 assert.equal(c.checkoutAvailable,false);
 assert.equal(c.entitlementGranted,false);
 assert.ok(Object.isFrozen(c));
});
test('standard list estimate covers all four components and annual calculation',()=>{
 const input={billableMembers:10,additionalDatabaseGb:5,managedStorageTb:1,interval:'monthly' as const};
 const m=estimateStandardOrganization(input);
 assert.deepEqual([m.baseMonthlyCents,m.additionalMembersMonthlyCents,m.databaseMonthlyCents,m.managedStorageMonthlyCents,m.monthlyTotalCents,m.intervalTotalCents,m.totalDatabaseGb],[2900,900,500,1000,5300,5300,6]);
 assert.equal(estimateStandardOrganization({...input,interval:'annual'}).intervalTotalCents,63600);
 assert.equal(estimateStandardOrganization({billableMembers:1,additionalDatabaseGb:0,managedStorageTb:0,interval:'monthly'}).monthlyTotalCents,2900);
});
test('standard pricing rejects fractional, negative, overflow and invalid interval quantities',()=>{
 const input={billableMembers:1,additionalDatabaseGb:0,managedStorageTb:0,interval:'monthly' as const};
 for(const patch of [{billableMembers:0},{billableMembers:1.5},{billableMembers:1_000_000_001},{additionalDatabaseGb:-1},{additionalDatabaseGb:0.5},{additionalDatabaseGb:100001},{managedStorageTb:100001},{managedStorageTb:NaN},{managedStorageTb:Infinity}])assert.throws(()=>estimateStandardOrganization({...input,...patch}),RangeError);
 assert.throws(()=>estimateStandardOrganization({...input,interval:'weekly' as never}),RangeError);
});
test('read-only public catalog serves no account data and cannot activate billing',async()=>{
 let upstream=0;
 const app=createApp(undefined,async()=>{upstream++;throw Error('Unexpected upstream');});
 app.listen(0,'127.0.0.1');await once(app,'listening');
 const origin='http://127.0.0.1:'+(app.address() as AddressInfo).port;
 try {
  const res=await fetch(origin+'/api/v1/pricing/standard');
  assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'no-store');
  assert.deepEqual(await res.json(),c);
  assert.equal((await fetch(origin+'/api/v1/pricing/standard',{method:'POST'})).status,405);
  assert.equal((await fetch(origin+'/api/v1/pricing/standard?orgId=other')).status,400);
  assert.equal((await fetch(origin+'/api/v1/billing')).status,503);
  assert.equal((await fetch(origin+'/ready')).status,503);
  assert.equal(upstream,0);
 } finally {await new Promise<void>((resolve,reject)=>app.close(err=>err?reject(err):resolve()));}
});
