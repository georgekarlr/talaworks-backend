import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createBoundMultipartCommitService} from '../src/storage/multipart-commit-worker.ts';
import {buildDestinationManifest,type DestinationMode} from '../src/storage/destination-manifest.ts';
import {planMultipart} from '../src/storage/multipart-contract.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
import type {MultipartScope} from '../src/storage/multipart-orchestrator.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const managed={destinationId:uid(1),accountId:'fixture-managed',bucketId:'managed-bucket',prefix:'managed/',keyId:'managed-key',applicationKey:'synthetic-managed-test-key'};
const byos={destinationId:uid(2),accountId:'fixture-byos',bucketId:'byos-bucket',prefix:'byos/',keyId:'byos-key',applicationKey:'synthetic-byos-test-key'};
const manifest=buildDestinationManifest([managed],[byos]);
const sessionId=uid(3),objectId=uid(4),attemptId=uid(5),generation='fixture-generation';
const bytes=Buffer.alloc(5000001,8),g=planMultipart(bytes.length),sha256=createHash('sha256').update(bytes).digest('hex');
const scope:MultipartScope={submissionId:uid(6),draftId:null,reservationId:uid(7),caseRevision:1,revision:1};
const receipt={attachmentId:uid(8),submissionId:scope.submissionId,slotId:uid(9),revision:2,bytes:bytes.length,mime:'application/pdf'};
function fixture(mode:DestinationMode,fault?:'binding'|'account'|'public'|'generation'|'object'|'hash'|'lost'){
 const selected=mode==='byos'?byos:managed,binding=manifest.find(x=>x.mode===mode)!;
 const name=selected.prefix+selected.destinationId+'/'+objectId,calls:string[]=[];
 const target={...g,sessionId,objectId,destinationId:selected.destinationId,sha256,expiresAt:200};
 const status={action:'status',progress:{...g,sessionId,state:'finalize_pending',confirmedParts:g.partCount,confirmedBytes:g.bytes,pendingPart:null},target,transferAttemptId:attemptId,fingerprint:fault==='binding'?'e'.repeat(64):binding.fingerprint,mode,providerId:generation,partAttemptId:null,intents:[],finished:true};
 let committed=false;
 const pool:TransferPool={async connect(){let write=false;return {async query(sql,args){
  if(sql.includes('attachment_bind_runtime')){assert.deepEqual(JSON.parse(String(args?.[0])),manifest);return {rows:[{ready:true}]};}
  if(sql.includes('tw_identity.service_multipart_lookup_commit(')){calls.push('lookup');return {rows:[{value:committed?receipt:null}]};}
  if(sql.includes('tw_identity.service_multipart_scoped_work(')){calls.push('status');return {rows:[{value:status}]};}
  if(sql.includes('tw_identity.service_multipart_commit_verified(')){calls.push('write');assert.deepEqual(args,[scope.submissionId,null,scope.reservationId,1,1,sessionId,attemptId,objectId,selected.destinationId,binding.fingerprint,mode,generation,bytes.length,sha256,200]);write=true;return {rows:[{value:receipt}]};}
  if(sql==='COMMIT'&&write){committed=true;if(fault==='lost')throw Error('lost acknowledgement');}
  if(sql==='ROLLBACK')write=false;
  return {rows:[]};},release(){}};}};
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input)),method=u.pathname.split('/')[3];calls.push(method);
  assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');
  if(method==='b2_authorize_account'){
   assert.equal(new Headers(init?.headers).get('Authorization'),'Basic '+Buffer.from(selected.keyId+':'+selected.applicationKey).toString('base64'));
   return Response.json({accountId:fault==='account'?'foreign':selected.accountId,authorizationToken:'token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:selected.bucketId}],namePrefix:selected.prefix+selected.destinationId+'/',capabilities:['readFiles','writeFiles','listBuckets']}}}});
  }
  if(method==='b2_list_buckets'){assert.deepEqual(JSON.parse(String(init?.body)),{accountId:selected.accountId,bucketId:selected.bucketId});return Response.json({buckets:[{bucketId:selected.bucketId,bucketType:fault==='public'?'allPublic':'allPrivate'}]});}
  if(method==='b2_download_file_by_id'){
   assert.equal(u.searchParams.get('fileId'),generation);assert.equal(new Headers(init?.headers).get('Accept-Encoding'),'identity');
   return new Response(fault==='hash'?Buffer.alloc(bytes.length):bytes,{headers:{'X-Bz-File-Id':fault==='generation'?'other':generation,'X-Bz-File-Name':encodeURIComponent(fault==='object'?name+'other':name),'Content-Length':String(bytes.length)}});
  }
  throw Error('unexpected provider operation');
 };
 const run=createBoundMultipartCommitService(pool,async()=>({principalId:uid(10),sessionId:uid(11)}),[managed],[byos],http,()=>100);
 return {run,calls};
}
test('bound commit reads only the exact managed or BYOS generation from its derived manifest',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const f=fixture(mode);assert.deepEqual(await f.run(scope,sessionId,new AbortController().signal),receipt);assert.deepEqual(f.calls,['lookup','status','b2_authorize_account','b2_list_buckets','b2_download_file_by_id','status','write']);}
});
test('bound commit rejects binding, account, privacy, generation, object and integrity mismatches',async()=>{
 for(const fault of ['binding','account','public','generation','object','hash'] as const){const f=fixture('byos',fault);await assert.rejects(f.run(scope,sessionId,new AbortController().signal));assert.equal(f.calls.includes('write'),false);if(fault==='binding')assert.deepEqual(f.calls,['lookup','status']);}
});
test('bound commit explicit receipt recovery makes no further provider call',async()=>{
 const f=fixture('talaworks_managed','lost');await assert.rejects(f.run(scope,sessionId,new AbortController().signal));const n=f.calls.length;assert.deepEqual(await f.run(scope,sessionId,new AbortController().signal),receipt);assert.deepEqual(f.calls.slice(n),['lookup']);
});
test('bound commit rejects invalid configuration and duplicate destinations before database or provider access',()=>{
 const pool:TransferPool={async connect(){throw Error('unexpected database connection');}};
 const verify=async()=>({principalId:uid(10),sessionId:uid(11)});
 for(const [m,b] of [[[],[]],[[managed],[managed]],[[{...managed,prefix:'wrong/prefix/'}],[]],[[{...managed,extra:true}],[]]] as const)assert.throws(()=>createBoundMultipartCommitService(pool,verify,m,b));
});
