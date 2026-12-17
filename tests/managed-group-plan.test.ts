import test from 'node:test';
import assert from 'node:assert/strict';
import {planManagedGroups} from '../src/storage/managed-group-plan.ts';
import {verifyManagedDestination} from '../src/storage/b2-private-store.ts';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';

const uid=(n:number)=>'aaaaaaaa-1111-4000-8000-'+String(n).padStart(12,'0');
const budget={maxHeldAttempts:1,maxHeldBytes:1024};
const group=(n:number,org=1)=>({orgId:uid(org),groupId:uid(n+100),destinationId:uid(n+200),quotaBytes:2048,budget});
const input={projectRef:'x'.repeat(20),accountId:'fixture',bucketId:'test',globalBudget:budget,groups:[group(1),group(2),group(3,2)]};

test('one private bucket, one stable organization prefix and distinct group scopes',async()=>{
 const plan=planManagedGroups(input);
 const [one,two,three]=plan.scopes;
 assert.equal(one.prefix,'org-'+uid(1)+'/');
 assert.equal(one.prefix,two.prefix);
 assert.notEqual(one.namePrefix,two.namePrefix);
 assert.notEqual(one.prefix,three.prefix);
 assert.ok(plan.offlineOnly&&plan.destinations.every(d=>!d.enabled&&d.verifiedAt===null));
 assert.equal(plan.initialRegistrationSql.match(/register_canonical_destination_v3/g)?.length,3);
 const binding={accountId:input.accountId,bucketId:input.bucketId,destinationId:one.destinationId,prefix:one.prefix};
 assert.equal(plan.manifest[0].fingerprint,destinationFingerprint('talaworks_managed',binding));
 const config={...binding,expectedAccountId:input.accountId,keyId:'fixture',applicationKey:'fixture-only'};
 const verify=(namePrefix:string)=>verifyManagedDestination(config,AbortSignal.timeout(3000),async url=>{
  if(String(url).endsWith('/b2_list_buckets'))return Response.json({buckets:[{bucketId:input.bucketId,bucketType:'allPrivate'}]});
  const allowed={buckets:[{id:input.bucketId}],namePrefix,capabilities:['listBuckets','readFiles','writeFiles']};
  return Response.json({accountId:input.accountId,authorizationToken:'fixture',apiInfo:{storageApi:{
   apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed}}});
 });
 await verify(one.namePrefix);
 for(const other of [one.prefix,two.namePrefix,three.namePrefix,''])await assert.rejects(verify(other));
});

test('reject ambiguous groups, path overrides, unauthorized fields and absent limits',()=>{
 for(const groups of [[],[group(1),{...group(2),groupId:group(1).groupId}],[group(1),{...group(2),destinationId:group(1).destinationId}],
  [{...group(1),orgId:'../escape'}],[{...group(1),prefix:'other/'}],[{...group(1),quotaBytes:0}],
  [{...group(1),quotaBytes:10}],[{...group(1),budget:undefined}],Array.from({length:33},(_,i)=>group(i))]){
  assert.throws(()=>planManagedGroups({...input,groups}));
 }
 assert.throws(()=>planManagedGroups({...input,applicationKey:'forbidden'}));
});
