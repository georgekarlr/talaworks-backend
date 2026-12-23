import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {checkManagedDestination,type ManagedSnapshot,type ManagedScope} from '../src/storage/managed-preflight.ts';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';

const uid=(n:number)=>'aedf2001-22aa-4a22-9828-'+String(n).padStart(12,'0');
const scope={orgId:uid(1),destinationId:uid(2),groupId:uid(3)};
const prefix='org-'+scope.orgId+'/',full=prefix+scope.destinationId+'/';
const config={accountId:'fixture',bucketId:'private-fixture',destinationId:scope.destinationId,prefix,
 keyId:'fixture-id',applicationKey:'fixture-value-for-test-only'};
const fingerprint=destinationFingerprint('talaworks_managed',config);
const snapshot={...scope,fingerprint,quota:'600000000',allowance:'1000000000',revision:'455',observedAt:'2027-05-12T09:12:30+00:00'};
const denied={message:'MANAGED_DESTINATION_NOT_CONFIRMED'};

function fixture(problem='',record:boolean|'activate'=true){
 const calls:string[]=[],dbCalls:boolean[]=[];
 const abort=new AbortController();
 const db=async(target:ManagedScope,before:ManagedSnapshot|null,save:boolean,activation:boolean)=>{
  assert.equal(activation,record==='activate');
  assert.deepEqual(target,scope);
  dbCalls.push(save);
  if(!before){
   if(problem==='unpaid')throw Error('internal reason');
   if(problem==='mismatch')return {...snapshot,fingerprint:'0'.repeat(64)};
   if(problem==='other')return {...snapshot,groupId:uid(4)};
   if(problem==='over')return {...snapshot,quota:'1000000001'};
   return snapshot;
  }
  assert.deepEqual(before,snapshot);
  if(problem==='expired')throw Error('changed');
  return {enabled:activation?problem!=='disabled':problem==='enabled',recorded:save};
 };
 const http:typeof fetch=async(url,init)=>{
  const method=String(url).split('/').pop()!;
  calls.push(method);
  assert.equal(init?.redirect,'manual');
  const json=(v:unknown)=>Response.json(v);
  if(method==='b2_authorize_account'){
   assert.equal(String(url),'https://api.backblazeb2.com/b2api/v4/b2_authorize_account');
   return json({accountId:'fixture',authorizationToken:'fixture-token',apiInfo:{storageApi:{
    apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',
    allowed:{buckets:[{id:config.bucketId}],namePrefix:problem==='wrong-prefix'?prefix:full,
     capabilities:['listBuckets','readFiles','writeFiles','listFiles',...(problem==='excess'?['deleteFiles']:[])]}
   }}});
  }
  const body=JSON.parse(String(init?.body));
  assert.equal(body.bucketId,config.bucketId);
  if(method==='b2_list_buckets')return json({buckets:[{bucketId:config.bucketId,bucketType:problem==='public'?'allPublic':'allPrivate'}]});
  assert.equal(body.maxFileCount,1);
  if(method==='b2_list_file_versions'){
   assert.equal(body.prefix,full);
   return json({files:problem==='existing'?[{}]:[],nextFileName:problem==='more'?'next':null,nextFileId:null});
  }
  assert.equal(method,'b2_list_unfinished_large_files');
  assert.equal(body.namePrefix,full);
  if(problem==='aborted')abort.abort();
  return json({files:problem==='unfinished'?[{}]:[],nextFileId:problem==='partial'?'next':null});
 };
 const run=()=>checkManagedDestination(scope,config,record,db,abort.signal,http);
 return {run,calls,dbCalls,http};
}

test('read-only and recorded checks revalidate exactly one managed folder without uploading',async()=>{
 for(const record of [false,true]){
  const f=fixture('',record);
  assert.deepEqual(await f.run(),{status:record?'recorded':'checked',enabled:false});
  assert.deepEqual(f.dbCalls,[false,record]);
  assert.deepEqual(f.calls,['b2_authorize_account','b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files']);
 }
});
test('stale or unrelated scopes never reach the provider',async()=>{
 for(const mode of ['unpaid','over','other','mismatch']){
  const f=fixture(mode);
  await assert.rejects(f.run(),denied);
  assert.deepEqual(f.calls,[]);
 }
});
test('extra capabilities do not change the fixed managed check',async()=>{
 const f=fixture('excess');
 await f.run();
 assert.deepEqual(f.calls,['b2_authorize_account','b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files']);
});
test('public, nonempty or inconclusive destinations never reach recording',async()=>{
 for(const mode of ['wrong-prefix','public','existing','more','unfinished','partial','aborted']){
  const f=fixture(mode);
  await assert.rejects(f.run(),denied);
  assert.deepEqual(f.dbCalls,[false]);
 }
});
test('a changed allowance or unexpected activation fails final confirmation',async()=>{
 for(const mode of ['expired','enabled']){
  const f=fixture(mode);
  await assert.rejects(f.run(),denied);
  assert.deepEqual(f.dbCalls,[false,true]);
 }
});
test('operator command rejects malformed secrets without echoing input',()=>{
 const r=spawnSync(process.execPath,[fileURLToPath(new URL('../scripts/check-managed-destination.ts',import.meta.url)),
 scope.orgId,scope.groupId,scope.destinationId,'--check'],{env:{PGSERVICE:'fixture'},input:'invalid-'+config.applicationKey,encoding:'utf8'});
 assert.equal(r.status,1);
 assert.equal(r.stdout,'');
 assert.equal(r.stderr.trim(),'MANAGED_DESTINATION_NOT_CONFIRMED');
});

test('activation requires a second provider check and explicit confirmation from the database',async()=>{
 const f=fixture('','activate');
 assert.deepEqual(await f.run(),{status:'activated',enabled:true});
 assert.deepEqual(f.dbCalls,[false,true]);
 assert.deepEqual(f.calls,['b2_authorize_account','b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files']);
 for(const problem of ['unpaid','wrong-prefix','existing','unfinished','expired','disabled']){
  const blocked=fixture(problem,'activate');
  await assert.rejects(blocked.run(),denied);
  if(!['expired','disabled'].includes(problem))assert.deepEqual(blocked.dbCalls,[false]);
 }
});
test('unknown modes cannot reach the operator database',async()=>{
 const f=fixture('','unexpected' as 'activate');
 await assert.rejects(f.run(),denied);
 assert.deepEqual(f.dbCalls,[]);
 assert.deepEqual(f.calls,[]);
});

test('lost confirmation after the final database call never reports activation or retries',async()=>{
 const controller=new AbortController();
 const calls:boolean[]=[];
 const check=async(_scope:ManagedScope,before:ManagedSnapshot|null,save:boolean)=>{
  calls.push(save);
  if(!before)return snapshot;
  controller.abort();
  return {enabled:true,recorded:true};
 };
 const f=fixture('','activate');
 await assert.rejects(checkManagedDestination(scope,config,'activate',check,controller.signal,f.http),denied);
 assert.deepEqual(calls,[false,true]);
});
