import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,writeFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {multipartRuntimeRequested,prepareMultipartService} from '../src/storage/multipart-runtime.ts';
import {prepareAttachmentRuntime} from '../src/storage/attachment-runtime.ts';
import {multipartCleanupRuntimeConfig,runMultipartCleanupOnce} from '../src/storage/multipart-cleanup-runtime.ts';
import type {RestrictedPool} from '../src/storage/restricted-pool.ts';

const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const managed={destinationId:uid(1),accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'fixture/',keyId:'fixture-transfer-key',applicationKey:'synthetic-transfer-key-not-real'};
const cleanup={...managed,keyId:'fixture-cleanup-key',applicationKey:'synthetic-cleanup-key-not-real'};
const requested={TALAWORKS_MULTIPART_RUNTIME_ENABLED:'true',TALAWORKS_MULTIPART_RUNTIME_REVIEWED:'true',TALAWORKS_ATTACHMENT_TRANSFER_ENABLED:'true',TALAWORKS_ATTACHMENT_RUNTIME_REVIEWED:'true',TALAWORKS_FILE_LIFECYCLE_ENABLED:'true'};
const noPool=()=>{throw Error('unexpected pool');};
const noHttp:typeof fetch=async()=>{throw Error('unexpected provider call');};
test('default-off runtime does not connect or read provider configuration',async()=>{
 assert.equal(multipartRuntimeRequested({}),false);
 assert.equal(await prepareAttachmentRuntime({},noPool,noHttp),null);
 for(const key of Object.keys(requested)){
  if(key==='TALAWORKS_MULTIPART_RUNTIME_ENABLED')continue;
  assert.throws(()=>multipartRuntimeRequested({...requested,[key]:'false'}));
 }
 assert.equal(multipartRuntimeRequested(requested),true);
 assert.throws(()=>multipartRuntimeRequested({...requested,TALAWORKS_MULTIPART_RUNTIME_ENABLED:'1'}));
 await assert.rejects(prepareAttachmentRuntime({TALAWORKS_MULTIPART_RUNTIME_ENABLED:'true'},noPool,noHttp),/ATTACHMENT_RUNTIME_NOT_READY/);
});
function provider(capabilities:string[],privateBucket=true){
 const calls:string[]=[];
 const http:typeof fetch=async(input,init)=>{
  assert.equal(init?.redirect,'manual');
  const method=new URL(String(input)).pathname.split('/')[3];calls.push(method);
  if(method==='b2_authorize_account')return Response.json({accountId:managed.accountId,authorizationToken:'fixture-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:managed.bucketId}],namePrefix:managed.prefix+managed.destinationId+'/',capabilities}}}});
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:managed.bucketId,bucketType:privateBucket?'allPrivate':'allPublic'}]});
  throw Error('unexpected provider operation');
 };
 return {http,calls};
}
test('service composition checks scoped list permission and private bucket without writes',async()=>{
 const pool:RestrictedPool={connect:async()=>{throw Error('unexpected database work');},end:async()=>{}};
 const capabilities=['readFiles','writeFiles','listBuckets','listFiles'];
 const f=provider(capabilities);
 const factory=await prepareMultipartService(pool,{stores:[managed],byosStores:[]},f.http);
 assert.deepEqual(f.calls,['b2_authorize_account','b2_list_buckets']);
 const a=factory(async()=>({principalId:uid(2),sessionId:uid(3)}));
 const b=factory(async()=>({principalId:uid(4),sessionId:uid(5)}));
 assert.notEqual(a,b);
 assert.deepEqual(Object.keys(a).sort(),['begin','commit','finish','status','uploadPart']);
 for(const p of [provider(capabilities.filter(x=>x!=='listFiles')),provider([...capabilities,'deleteFiles']),provider(capabilities,false)]){
  await assert.rejects(prepareMultipartService(pool,{stores:[managed],byosStores:[]},p.http));
 }
 assert.equal(f.calls.length,2);
});
test('cleanup defaults off, requires reviewed distinct credential configuration and rejects legacy file reuse',()=>{
 assert.equal(multipartCleanupRuntimeConfig({},'talaworks_managed',()=>{throw Error('unexpected secret read');}),null);
 const env={TALAWORKS_MULTIPART_MANAGED_CLEANUP_ENABLED:'true',TALAWORKS_MULTIPART_MANAGED_CLEANUP_REVIEWED:'true',TALAWORKS_MULTIPART_MANAGED_CLEANUP_FILE:'multipart',TALAWORKS_MANAGED_CLEANUP_FILE:'legacy',SUPABASE_URL:'https://abcdefghijklmnopqrst.supabase.co',TALAWORKS_CLEANUP_DB_PASSWORD_FILE:'password',TALAWORKS_CLEANUP_DB_CA_FILE:'ca'};
 const read=(p:string)=>{const values:Record<string,string>={multipart:JSON.stringify(cleanup),password:'p'.repeat(32),ca:'-----BEGIN CERTIFICATE-----'};if(!(p in values))throw Error('unexpected read');return values[p];};
 const c=multipartCleanupRuntimeConfig(env,'talaworks_managed',read)!;
 assert.equal(c.db.user,'tw_attachment_cleanup_login');
 assert.equal(c.binding.destinationId,managed.destinationId);
 assert.equal(c.store.keyId,cleanup.keyId);
 for(const patch of [{TALAWORKS_MULTIPART_MANAGED_CLEANUP_REVIEWED:'false'},{TALAWORKS_MULTIPART_MANAGED_CLEANUP_FILE:'legacy'},{TALAWORKS_ATTACHMENT_DESTINATIONS_FILE:'multipart'}])assert.throws(()=>multipartCleanupRuntimeConfig({...env,...patch},'talaworks_managed',read));
});
test('explicit worker closes its dedicated pool and makes no provider calls after database denial',async()=>{
 const dir=mkdtempSync(join(tmpdir(),'tw-multipart-runtime-'));
 try{
  const write=(n:string,s:string)=>{const p=join(dir,n);writeFileSync(p,s,{mode:0o600});return p;};
  const env={TALAWORKS_MULTIPART_MANAGED_CLEANUP_ENABLED:'true',TALAWORKS_MULTIPART_MANAGED_CLEANUP_REVIEWED:'true',TALAWORKS_MULTIPART_MANAGED_CLEANUP_FILE:write('key',JSON.stringify(cleanup)),SUPABASE_URL:'https://abcdefghijklmnopqrst.supabase.co',TALAWORKS_CLEANUP_DB_PASSWORD_FILE:write('password','p'.repeat(32)),TALAWORKS_CLEANUP_DB_CA_FILE:write('ca','-----BEGIN CERTIFICATE-----')};
  let closed=0,providerCalls=0;
  const calls:string[]=[];
  const pool:RestrictedPool={async connect(){return {async query(sql){calls.push(sql);if(sql.includes('tw_identity.worker_multipart_begin_cleanup('))throw Error('denied');return {rows:[]};},release(){}};},async end(){closed++;}};
  await assert.rejects(runMultipartCleanupOnce(env,uid(9),'talaworks_managed',c=>{assert.equal(c.user,'tw_attachment_cleanup_login');return pool;},async()=>{providerCalls++;throw Error('unexpected provider call');}));
  assert.equal(closed,1);assert.equal(providerCalls,0);assert.ok(calls.includes('ROLLBACK'));
  await assert.rejects(runMultipartCleanupOnce({},uid(9),'talaworks_managed',noPool,noHttp));
 }finally{rmSync(dir,{recursive:true,force:true});}
});
