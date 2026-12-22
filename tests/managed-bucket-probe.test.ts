import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,rmSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {runManagedBucketProbe} from '../src/ops/managed-bucket-probe.ts';

const config={accountId:'fixture-account',bucketId:'fixture-id',bucketName:'fixture-bucket',
 keyId:'fixture-key',applicationKey:'fixture-credential-never-real'};
const env={TALAWORKS_MANAGED_BUCKET_PROBE_FILE:'/fixture/config',TALAWORKS_MANAGED_BUCKET_PROBE_REVIEWED:'true'};
const args=['--check'];
const read=()=>JSON.stringify(config);
const authUrl='https://api.backblazeb2.com/b2api/v4/b2_authorize_account';
const apiUrl='https://api001.backblazeb2.com';
const bucketUrl=apiUrl+'/b2api/v4/b2_list_buckets';
const token='fixture-token';
const allowed={buckets:[{id:config.bucketId,name:config.bucketName}],namePrefix:null,capabilities:['listBuckets','readBucketEncryption']};
const storageApi={apiUrl,allowed};
const auth={accountId:config.accountId,authorizationToken:token,apiInfo:{storageApi}};
const encryption={isClientAuthorizedToRead:true,value:{algorithm:'AES256',mode:'SSE-B2'}};
const bucket={accountId:config.accountId,bucketId:config.bucketId,bucketName:config.bucketName,
 bucketType:'allPrivate',defaultServerSideEncryption:encryption};
const denied={exitCode:1,message:'Managed bucket policy unconfirmed.'};

function fixture(first:unknown=auth,second:unknown={buckets:[bucket]}){
 const calls:{url:string;init:RequestInit}[]=[];
 const http:typeof fetch=async(input,init={})=>{
  calls.push({url:String(input),init});
  const response=calls.length===1?first:second;
  return response instanceof Response?response:Response.json(response);
 };
 return {http,calls};
}

test('only authorized, private, encrypted bucket metadata can pass without group enrollment',async()=>{
 for(const name of [config.bucketName,null]){
  const scope={...allowed,buckets:[{id:config.bucketId,name}]};
  const f=fixture({...auth,apiInfo:{storageApi:{...storageApi,allowed:scope}}});
  const result=await runManagedBucketProbe(args,env,f.http,read);
  assert.equal(result.exitCode,0);
  assert.doesNotMatch(result.message,/fixture/);
  assert.deepEqual(f.calls.map(c=>[c.url,c.init.method]),[[authUrl,'GET'],[bucketUrl,'POST']]);
  for(const {init} of f.calls){
   assert.equal(init.redirect,'manual');assert.equal(init.cache,'no-store');assert.ok(init.signal);
  }
  assert.equal(f.calls[0].init.body,undefined);
  assert.equal(new Headers(f.calls[0].init.headers).get('Authorization'),'Basic '+Buffer.from(config.keyId+':'+config.applicationKey).toString('base64'));
  assert.equal(new Headers(f.calls[1].init.headers).get('Authorization'),token);
  assert.deepEqual(JSON.parse(String(f.calls[1].init.body)),{accountId:config.accountId,bucketId:config.bucketId});
 }
});

test('no configuration read or network without explicit opt-in, closed switches and isolated input',async()=>{
 let reads=0;
 const f=fixture();
 for(const overrides of [{TALAWORKS_MANAGED_BUCKET_PROBE_REVIEWED:'false'},{TALAWORKS_MANAGED_BUCKET_PROBE_FILE:''},
  {TALAWORKS_ATTACHMENT_TRANSFER_ENABLED:'true'},{TALAWORKS_TEST_ENABLED:'0'},{NODE_TLS_REJECT_UNAUTHORIZED:'0'},
  {TALAWORKS_MANAGED_CLEANUP_FILE:env.TALAWORKS_MANAGED_BUCKET_PROBE_FILE}]){
  assert.deepEqual(await runManagedBucketProbe(args,{...env,...overrides},f.http,()=>{reads++;return read();}),denied);
 }
 for(const invalid of [[],['--activate'],['--check','extra']]){
  assert.equal((await runManagedBucketProbe(invalid,env,f.http,()=>{reads++;return read();})).exitCode,64);
 }
 assert.equal(reads,0);assert.equal(f.calls.length,0);
});

test('rejects malformed or repurposed secrets before authorization',async()=>{
 const f=fixture();
 for(const input of ['{','null',JSON.stringify([config]),...[
  {destinationId:'unrelated'},{bucketId:''},{accountId:42},{bucketName:'wrong/path'},
  {applicationKey:'too-short'},{keyId:'bad:separator'}].map(change=>JSON.stringify({...config,...change}))]){
  assert.deepEqual(await runManagedBucketProbe(args,env,f.http,()=>input),denied);
 }
 assert.equal(f.calls.length,0);
});

test('wrong scope, extra privileges and untrusted origins stop before bucket lookup',async()=>{
 const caps=allowed.capabilities;
 for(const first of [{...auth,accountId:'other'},{...auth,authorizationToken:''},
  ...['https://api001.backblazeb2.com.invalid','http://api001.backblazeb2.com','https://user@api001.backblazeb2.com',apiUrl+'/other']
   .map(url=>({...auth,apiInfo:{storageApi:{...storageApi,apiUrl:url}}})),
  ...[{buckets:[]},{buckets:[...allowed.buckets,...allowed.buckets]},{buckets:[{id:'other',name:null}]},
   {buckets:[{id:config.bucketId,name:'other'}]},{namePrefix:'group/'},{capabilities:['listBuckets']},
   {capabilities:['listBuckets','listBuckets']},
   ...['listFiles','readFiles','writeFiles','deleteFiles','writeBucketEncryption','listAllBucketNames'].map(c=>({capabilities:[...caps,c]}))]
   .map(change=>({...auth,apiInfo:{storageApi:{...storageApi,allowed:{...allowed,...change}}}}))]){
  const f=fixture(first);assert.deepEqual(await runManagedBucketProbe(args,env,f.http,read),denied);
  assert.deepEqual(f.calls.map(x=>x.url),[authUrl]);
 }
});

test('a hidden encryption setting, public bucket, or identity mismatch cannot pass',async()=>{
 for(const buckets of [[],[bucket,bucket],...[{accountId:'other'},{bucketId:'other'},{bucketName:'other'},
  {bucketType:'allPublic'},...[
   undefined,null,{isClientAuthorizedToRead:false,value:null},{...encryption,isClientAuthorizedToRead:false},
   {...encryption,value:null},{...encryption,value:{algorithm:'AES256',mode:null}},
   {...encryption,value:{algorithm:'unknown',mode:'SSE-B2'}}].map(defaultServerSideEncryption=>({defaultServerSideEncryption}))]
   .map(change=>[{...bucket,...change}])]){
  const f=fixture(auth,{buckets});assert.deepEqual(await runManagedBucketProbe(args,env,f.http,read),denied);
  assert.deepEqual(f.calls.map(x=>x.url),[authUrl,bucketUrl]);
 }
});

test('redacts provider errors, refuses redirects and bounded-response failures without retries',async()=>{
 for(const step of [1,2]){
  for(const response of [Response.redirect('https://other.invalid',307),new Response('fixture-error',{status:503}),
   new Response('invalid json'),Response.json({padding:'x'.repeat(65536)})]){
   const f=step===1?fixture(response):fixture(auth,response);
   assert.deepEqual(await runManagedBucketProbe(args,env,f.http,read),denied);
   assert.equal(f.calls.length,step);
  }
  const f=fixture();
  const signal=new AbortController();
  const http:typeof fetch=async(input,init)=>{
   const result=await f.http(input,init);
   if(f.calls.length===step)signal.abort();
   return result;
  };
  assert.deepEqual(await runManagedBucketProbe(args,env,http,read,signal.signal),denied);
  assert.equal(f.calls.length,step);
 }
 assert.deepEqual(await runManagedBucketProbe(args,env,async()=>{throw Error(config.applicationKey);},read),denied);
});

test('a timed out lookup cannot succeed or trigger a retry',async()=>{
 const f=fixture();
 const signal=AbortSignal.timeout(30);
 const http:typeof fetch=async(input,init)=>{
  const response=await f.http(input,init);
  if(f.calls.length===1)return response;
  return new Promise<Response>((resolve,reject)=>{
   const timer=setTimeout(()=>resolve(response),250);
   init?.signal?.addEventListener('abort',()=>{clearTimeout(timer);reject(Error('timeout'));},{once:true});
  });
 };
 assert.deepEqual(await runManagedBucketProbe(args,env,http,read,signal),denied);
 assert.equal(signal.aborted,true);
 assert.deepEqual(f.calls.map(x=>x.url),[authUrl,bucketUrl]);
});

test('CLI refuses invalid protected input and never echoes its contents',()=>{
 const dir=mkdtempSync(join(process.cwd(),'.managed-policy-'));
 try{
  const path=join(dir,'input');
  writeFileSync(path,'invalid '+config.applicationKey,{mode:0o600});
  const result=spawnSync(process.execPath,['scripts/verify-managed-bucket.ts','--check'],{
   env:{...env,TALAWORKS_MANAGED_BUCKET_PROBE_FILE:path},encoding:'utf8',timeout:5000});
  assert.equal(result.status,1);assert.equal(result.stdout,'');assert.equal(result.stderr.trim(),denied.message);
 }finally{rmSync(dir,{recursive:true,force:true});}
});
