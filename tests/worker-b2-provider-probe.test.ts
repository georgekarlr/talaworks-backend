import test from 'node:test';
import assert from 'node:assert/strict';
import {probeWorkerB2} from '../src/workers/b2-provider-probe.ts';
const config={destinationId:'11111111-1111-4111-8111-111111111111',accountId:'test-account',bucketId:'test-bucket',prefix:'dev/',keyId:'test-key',applicationKey:'synthetic-key-not-real-123'};
const env={TALAWORKS_B2_PROBE_REVIEWED:'true',TALAWORKS_B2_PROBE_CONFIG:JSON.stringify(config)};
function fixture(bucketType='allPrivate',namePrefix=config.prefix+config.destinationId+'/'){
 const calls:string[]=[];
 const http:typeof fetch=async(input,init)=>{
  const url=String(input);calls.push(url);
  assert.equal(init?.cache,'no-store');assert.equal(init?.redirect,'manual');
  if(url==='https://api.backblazeb2.com/b2api/v4/b2_authorize_account')return Response.json({accountId:config.accountId,authorizationToken:'synthetic-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:config.bucketId}],namePrefix,capabilities:['listBuckets','listFiles','readFiles','writeFiles']}}}});
  assert.equal(url,'https://api001.backblazeb2.com/b2api/v4/b2_list_buckets');
  assert.equal(init?.method,'POST');
  return Response.json({buckets:[{bucketId:config.bucketId,bucketType}]});
 };
 return {http,calls};
}
test('default off and enabled features never call provider',async()=>{
 const f=fixture();
 assert.deepEqual(await probeWorkerB2({},f.http),{status:'disabled'});
 assert.deepEqual(await probeWorkerB2({...env,TALAWORKS_ATTACHMENT_ENABLED:'true'},f.http),{status:'unconfirmed'});
 assert.equal(f.calls.length,0);
});
test('valid scoped private bucket uses only authorization and bucket lookup',async()=>{
 const f=fixture();assert.deepEqual(await probeWorkerB2(env,f.http),{status:'verified'});assert.equal(f.calls.length,2);
});
test('public bucket, wrong scope, missing config and upstream failure fail closed',async()=>{
 const publicBucket=fixture('allPublic');assert.deepEqual(await probeWorkerB2(env,publicBucket.http),{status:'unconfirmed'});
 const wrong=fixture('allPrivate','wrong/');assert.deepEqual(await probeWorkerB2(env,wrong.http),{status:'unconfirmed'});assert.equal(wrong.calls.length,1);
 assert.deepEqual(await probeWorkerB2({TALAWORKS_B2_PROBE_REVIEWED:'true'},wrong.http),{status:'unconfirmed'});
 assert.deepEqual(await probeWorkerB2(env,async()=>{throw Error('sensitive test detail');}),{status:'unconfirmed'});
});
