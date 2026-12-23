import test from 'node:test';
import assert from 'node:assert/strict';
import {providerProbeConfig,runMultipartProviderProbe} from '../src/ops/multipart-provider-probe.ts';
const id='10000000-0000-4000-8000-000000000001',other='10000000-0000-4000-8000-000000000002';
const config={destinationId:id,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'fixture/',keyId:'fixture-key',applicationKey:'fixture-secret-not-real-000'};
const env={TALAWORKS_MULTIPART_PROVIDER_PROBE_REVIEWED:'true',TALAWORKS_ATTACHMENT_DESTINATIONS_FILE:'managed-transfer',TALAWORKS_BYOS_TRANSFER_FILE:'byos-transfer',TALAWORKS_MULTIPART_MANAGED_CLEANUP_FILE:'managed-cleanup',TALAWORKS_MULTIPART_BYOS_CLEANUP_FILE:'byos-cleanup'};
const read=(path:string)=>JSON.stringify(path.endsWith('transfer')?[{...config,destinationId:other},config]:config);
function fixture(cleanup:boolean,fault?:string){
 const calls:string[]=[];
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input)),method=u.pathname.split('/')[3];calls.push(method);assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');
  const caps=cleanup?['listFiles','deleteFiles','listBuckets','writeFiles']:['readFiles','writeFiles','listBuckets','listFiles'];
  if(method==='b2_authorize_account'){
   assert.equal(new Headers(init?.headers).get('authorization'),'Basic '+Buffer.from(config.keyId+':'+config.applicationKey).toString('base64'));
   return Response.json({accountId:fault==='account'?'foreign':config.accountId,authorizationToken:'synthetic-token',apiInfo:{storageApi:{apiUrl:fault==='origin'?'https://foreign.invalid':'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:fault==='bucket'?'foreign':config.bucketId}],namePrefix:fault==='prefix'?'fixture/':config.prefix+id+'/',capabilities:fault==='missing'?caps.slice(0,-1):fault==='extra'?[...caps,'writeKeys']:caps}}}});
  }
  if(method==='b2_list_buckets'){
   assert.deepEqual(JSON.parse(String(init?.body)),{accountId:config.accountId,bucketId:config.bucketId});
   return Response.json({buckets:[{bucketId:config.bucketId,bucketType:fault==='public'?'allPublic':'allPrivate'}]});
  }
  throw Error('unexpected provider operation');
 };
 return {http,calls};
}
test('all four probe selections load only one matching protected config and verify exact provider scope',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const)for(const purpose of ['transfer','cleanup'] as const){
  const f=fixture(purpose==='cleanup'),reads:string[]=[];
  const r=await runMultipartProviderProbe([mode,purpose,id,'--confirm'],env,f.http,p=>{reads.push(p);return read(p);});
  assert.equal(r.exitCode,0);assert.deepEqual(reads,[(mode==='byos'?'byos':'managed')+'-'+purpose]);assert.deepEqual(f.calls,['b2_authorize_account','b2_list_buckets']);
  assert.ok(!r.message.includes(id));assert.ok(!r.message.includes(config.applicationKey));
 }
});
test('disabled review, enabled feature, insecure TLS, path reuse, missing confirmation or absent destination make no provider call',async()=>{
 let calls=0;
 const http:typeof fetch=async()=>{calls++;throw Error('unexpected provider');};
 for(const patch of [{TALAWORKS_MULTIPART_PROVIDER_PROBE_REVIEWED:'false'},{TALAWORKS_MULTIPART_RUNTIME_ENABLED:'true'},{NODE_TLS_REJECT_UNAUTHORIZED:'0'},{TALAWORKS_MANAGED_CLEANUP_FILE:'managed-transfer'}]){
  assert.equal((await runMultipartProviderProbe(['talaworks_managed','transfer',id,'--confirm'],{...env,...patch},http,()=>{throw Error('unexpected secret read');})).exitCode,1);
 }
 assert.equal((await runMultipartProviderProbe(['talaworks_managed','transfer',id],env,http,read)).exitCode,64);
 assert.equal((await runMultipartProviderProbe(['talaworks_managed','transfer','10000000-0000-4000-8000-000000000099','--confirm'],env,http,read)).exitCode,1);
 assert.throws(()=>providerProbeConfig(env,'talaworks_managed','transfer',id,()=>JSON.stringify([config,config])));
 const a=new AbortController();a.abort();assert.equal((await runMultipartProviderProbe(['talaworks_managed','transfer',id,'--confirm'],env,http,read,a.signal)).exitCode,1);
 assert.equal(calls,0);
});
test('wrong account, bucket, prefix, capabilities, provider origin or bucket privacy fails closed and redacts details',async()=>{
 for(const purpose of ['transfer','cleanup'] as const)for(const fault of ['account','bucket','prefix','missing','extra','origin','public']){
  const f=fixture(purpose==='cleanup',fault);
  const r=await runMultipartProviderProbe(['byos',purpose,id,'--confirm'],env,f.http,read);
  assert.equal(r.exitCode,1,fault);
  assert.deepEqual(f.calls,fault==='public'?['b2_authorize_account','b2_list_buckets']:['b2_authorize_account']);
  assert.ok(!r.message.includes('fixture'));
 }
});
