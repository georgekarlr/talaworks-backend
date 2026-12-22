import test from 'node:test';
import assert from 'node:assert/strict';
import {planManagedGroups} from '../src/storage/managed-group-plan.ts';
import {verifyManagedDestination} from '../src/storage/b2-private-store.ts';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';

const uid=(n:number)=>'aaaaaaaa-1111-4000-8000-'+String(n).padStart(12,'0');
const input={accountId:'fixture',bucketId:'test'};
const planFor=(groups:unknown)=>planManagedGroups(input.accountId,input.bucketId,groups);
const group=(n:number,org=1)=>{
 const orgId=uid(org),destinationId=uid(200+n),prefix='org-'+orgId+'/';
 return {orgId,prefix,groupId:uid(100+n),destinationId,quotaBytes:'1024',allocatedBytes:'2048',allowanceBytes:'2048',
  fingerprint:destinationFingerprint('talaworks_managed',{...input,destinationId,prefix})};
};

test('one private bucket, one stable organization prefix and distinct group scopes',async()=>{
 const plan=planFor([group(1),group(2),group(3,2)]);
 const [one,two,three]=plan.scopes;
 assert.equal(one.prefix,'org-'+uid(1)+'/');
 assert.equal(one.prefix,two.prefix);
 assert.notEqual(one.namePrefix,two.namePrefix);
 assert.notEqual(one.prefix,three.prefix);
 assert.ok(plan.readOnly&&plan.scopes.every(s=>s.status==='binding-matches'));
 if(!one.namePrefix||!two.namePrefix||!three.namePrefix)assert.fail();
 const binding={accountId:input.accountId,bucketId:input.bucketId,destinationId:one.destinationId,prefix:one.prefix};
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

test('missing, exhausted or mismatched database allowances never yield key scopes',()=>{
 assert.deepEqual(planFor([]).scopes,[]);
 const pending={...group(1),destinationId:null,quotaBytes:null,fingerprint:null};
 for(const [row,status] of [
  [pending,'awaiting-allocation'],[{...pending,allowanceBytes:null},'no-current-allowance'],
  [{...group(1),allowanceBytes:'0'},'no-current-allowance'],
  [{...group(1),allowanceBytes:'2047'},'over-allocated'],
  [{...group(1),fingerprint:group(2).fingerprint},'binding-mismatch']
 ] as const){
  const [scope]=planFor([row]).scopes;
  assert.equal(scope.status,status);
  assert.equal(scope.namePrefix,undefined);
 }
 assert.equal(planFor([{...group(1),allowanceBytes:'9007199254740992',allocatedBytes:'9007199254740993'}]).scopes[0].status,'over-allocated');
});

test('reject duplicate destinations, mismatched snapshots, overrides and unknown fields',()=>{
 for(const groups of [[group(1),group(1)],[group(1),{...group(2),allowanceBytes:'10'}],
  [{...group(1),orgId:'../escape'}],[{...group(1),prefix:'other/'}],[{...group(1),quotaBytes:'0'}],
  [{...group(1),quotaBytes:'9999'}],[{...group(1),applicationKey:'forbidden'}]]){
  assert.throws(()=>planFor(groups));
 }
});

test('visible group allocations cannot exceed the organization total, even across interleaved rows',()=>{
 const rows=[group(1),group(2,2),group(3),group(4)];
 assert.throws(()=>planFor(rows),/MANAGED_GROUP_PLAN_DENIED/);
 // Paused groups are absent from the active inventory but still consume space.
 assert.ok(planFor(rows.slice(0,2)).scopes.every(s=>s.status==='binding-matches'));
 const large={allocatedBytes:'9007199254740992',allowanceBytes:'9007199254740992'};
 assert.throws(()=>planFor([{...group(1),...large,quotaBytes:'9007199254740991'},
  {...group(2),...large,quotaBytes:'2'}]),/MANAGED_GROUP_PLAN_DENIED/);
});
