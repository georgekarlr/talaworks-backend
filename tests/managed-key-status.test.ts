import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {managedRow} from '../src/storage/managed-application-key.ts';
import {managedKeyStatus} from '../src/workers/managed-key-status.ts';
import {subscriptionHandler} from '../deployment/subscriptions/subscription-handler.mjs';
import {createB2Access} from '../src/storage/b2-private-store.ts';
import {managedTransferConfig} from '../src/storage/destination-manifest.ts';

const bucket={accountId:'account',bucketId:'bucket',bucketName:'talaworks-production',bucketType:'allPrivate'};
const env={TALAWORKS_B2_KEY_ID:'fixture-key',TALAWORKS_B2_APPLICATION_KEY:'never-use-a-real-credential',
 TALAWORKS_B2_BUCKET_PIN:createHash('sha256').update('account:bucket:talaworks-production').digest('hex')};
const row={accountId:'account',bucketId:'bucket',prefix:'org-'+randomUUID()+'/',destinationId:randomUUID()};
const standard=['listBuckets','readFiles','listFiles','writeFiles','deleteFiles'];
function fixture(problem=''){
 const calls:string[]=[];
 const http:typeof fetch=async(url,init)=>{
  const method=String(url).split('/').pop()!;
  calls.push(method);
  assert.equal(init?.redirect,'manual');
  if(method==='b2_authorize_account'){
   if(problem==='redirect')return new Response(null,{status:302});
   return Response.json({authorizationToken:'fixture-token',accountId:problem==='foreign'?'other':'account',
    apiInfo:{storageApi:{apiUrl:problem==='host'?'https://other.invalid':'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',
    allowed:{buckets:problem==='all'?null:[{id:'bucket',name:bucket.bucketName}],namePrefix:problem==='prefix'?'wrong/':null,
     capabilities:problem==='missing'?['readFiles']:[...standard,'writeBuckets','readBucketEncryption']}}}});
  }
  assert.equal(method,'b2_list_buckets');
  assert.deepEqual(JSON.parse(String(init?.body)),{accountId:'account',bucketId:'bucket'});
  return Response.json({buckets:[{...bucket,bucketType:problem==='public'?'allPublic':'allPrivate'}]});
 };
 return {http,calls};
}
test('the key check is read only, redacts credentials and counts extra permissions',async()=>{
 const {http,calls}=fixture();
 assert.deepEqual(await managedKeyStatus({},http),{status:'missing'});
 assert.deepEqual(await managedKeyStatus(env,http),{status:'private',granted:['listBuckets','listFiles','readFiles','writeFiles','deleteFiles'],other:2,restricted:false});
 assert.deepEqual(calls,['b2_authorize_account','b2_list_buckets']);
 for(const problem of ['all','foreign','public','host','redirect','missing']){
  const f=fixture(problem);
  const v=await managedKeyStatus(env,f.http);
  assert.notEqual(v.status,'private');
  assert.equal(f.calls.length,problem==='public'?2:1);
 }
});
test('a managed bucket secret is constrained to the configured provider and application folder',async()=>{
 const config=managedTransferConfig(managedRow(row,env) as any);
 assert.throws(()=>managedRow({...row,bucketId:'other'},env));
 assert.throws(()=>managedRow({...row,prefix:'../'},env));
 const f=fixture(),access=createB2Access(config,f.http,false);
 const id=randomUUID();
 assert.equal(access.objectName(id),row.prefix+row.destinationId+'/'+id);
 await access.authorize(new AbortController().signal);
 assert.deepEqual(f.calls,['b2_authorize_account','b2_list_buckets']);
 for(const problem of ['foreign','prefix','public','all','missing'])
  await assert.rejects(createB2Access(config,fixture(problem).http,false).authorize(new AbortController().signal));
 await assert.rejects(createB2Access(config,f.http,true).authorize(new AbortController().signal));
});
test('storage checks require the live admin role and refuse request-supplied configuration',async()=>{
 const origin='https://app.example.test';
 const options={...env,FRONTEND_ORIGIN:origin,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
  TALAWORKS_SUBSCRIPTION_ADMIN_REVIEWED:'true',SUPABASE_URL:'https://example.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 const f=fixture();
 let superadmin=false;
 const handler=subscriptionHandler({},async(url:string,init:RequestInit)=>{
  if(!url.includes('supabase.co'))return f.http(url,init);
  assert.deepEqual(JSON.parse(String(init.body)),{p_input:{action:'access'}});
  return Response.json({superadmin});
 });
 const run=(input={})=>handler(new Request('https://talaworks-api.ceintelly.com/api/v1/subscription-admin',{method:'POST',
  headers:{origin,authorization:'Bearer synthetic-fixture-only-token','cf-connecting-ip':'192.0.2.1','content-type':'application/json','x-talaworks-contract':'2026-11-30.v1'},
  body:JSON.stringify({action:'storageAccess',...input})}),options,{});
 assert.equal((await run()).status,403);
 superadmin=true;
 assert.equal((await run({bucket:'foreign'})).status,400);
 assert.deepEqual(f.calls,[]);
 assert.equal((await run()).status,200);
 assert.equal(f.calls.length,2);
});
