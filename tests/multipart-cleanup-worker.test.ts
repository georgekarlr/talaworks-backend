import test from 'node:test';
import assert from 'node:assert/strict';
import {createBoundMultipartCleanupWorker} from '../src/storage/multipart-cleanup-worker.ts';
import {planMultipart} from '../src/storage/multipart-contract.ts';
import {destinationFingerprint,type DestinationMode} from '../src/storage/destination-manifest.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={destinationId:uid(1),accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'fixture/',keyId:'fixture-key',applicationKey:'synthetic-test-key-not-real'};
const sessionId=uid(2),objectId=uid(3),transferAttemptId=uid(4),cleanupKey=uid(5),providerId='fixture-generation';
const target={...planMultipart(5000001),destinationId:config.destinationId,sessionId,objectId,sha256:'b'.repeat(64),expiresAt:1};
const receipt={sessionId,bytes:target.bytes,released:true as const,revision:4};
const name=config.prefix+config.destinationId+'/'+objectId;
function fixture(mode:DestinationMode,fault?:'binding'|'account'|'public'|'lost-delete'|'lost-release'|'denied'){
 const fingerprint=destinationFingerprint(mode,config),calls:string[]=[];
 let stage:'delete'|'verify_absence'|'confirmed'='delete',present=true,charged=true,lost=false;
 const work=()=>({action:stage,cleanupKey,cleanupKind:'delete',providerId,transferAttemptId,mode,fingerprint:fault==='binding'?'e'.repeat(64):fingerprint,target});
 const evidence=[sessionId,cleanupKey,transferAttemptId,objectId,config.destinationId,fingerprint,mode,providerId,'delete'];
 const pool:TransferPool={async connect(){let pending:'begin'|'record'|'release'|undefined;return {async query(sql,args){
  if(sql.includes('tw_identity.worker_multipart_begin_cleanup(')){calls.push('db:begin');assert.deepEqual(args,[sessionId,config.destinationId,fingerprint,mode]);if(fault==='denied')throw Error('denied');pending='begin';return {rows:[{value:work()}]};}
  if(sql.includes('tw_identity.worker_multipart_record_cleanup_absent(')){calls.push('db:record');assert.deepEqual(args,evidence);assert.equal(present,false);pending='record';return {rows:[{value:{...work(),action:'confirmed'}}]};}
  if(sql.includes('tw_identity.worker_multipart_release_capacity(')){calls.push('db:release');assert.deepEqual(args,evidence);assert.equal(stage,'confirmed');pending='release';return {rows:[{value:receipt}]};}
  if(sql==='COMMIT'){
   if(pending==='begin'&&stage==='delete')stage='verify_absence';
   if(pending==='record')stage='confirmed';
   if(pending==='release'){if(charged){calls.push('capacity:released');charged=false;}if(fault==='lost-release'&&!lost){lost=true;throw Error('lost acknowledgement');}}
  }
  if(sql==='ROLLBACK')pending=undefined;
  return {rows:[]};},release(){}};}};
 const http:typeof fetch=async(input,init)=>{
  const method=new URL(String(input)).pathname.split('/')[3];calls.push(method);assert.equal(init?.redirect,'manual');
  if(method==='b2_authorize_account')return Response.json({accountId:fault==='account'?'foreign':config.accountId,authorizationToken:'fixture-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:config.bucketId}],namePrefix:config.prefix+config.destinationId+'/',capabilities:['listFiles','deleteFiles','listBuckets','writeFiles']}}}});
  const body=JSON.parse(String(init?.body));
  if(method==='b2_list_buckets'){assert.equal(body.bucketId,config.bucketId);return Response.json({buckets:[{bucketId:config.bucketId,bucketType:fault==='public'?'allPublic':'allPrivate'}]});}
  if(method==='b2_list_unfinished_large_files'){assert.equal(body.namePrefix,name);return Response.json({files:[],nextFileId:null});}
  if(method==='b2_list_file_versions'){assert.equal(body.prefix,name);return Response.json({files:present?[{accountId:config.accountId,bucketId:config.bucketId,fileName:name,fileId:providerId,action:'upload',contentLength:target.bytes,contentType:'application/octet-stream',contentSha1:'none',fileInfo:{tw_session_id:sessionId,tw_sha256:target.sha256}}]:[],nextFileId:null,nextFileName:null});}
  if(method==='b2_delete_file_version'){assert.deepEqual(body,{fileName:name,fileId:providerId});assert.equal(stage,'verify_absence');present=false;if(fault==='lost-delete')throw Error('lost response');return Response.json({fileId:providerId,fileName:name});}
  throw Error('unexpected provider request');
 };
 return {run:createBoundMultipartCleanupWorker(pool,mode,config,http),calls,charged:()=>charged};
}
test('concrete worker uses the same physical binding for managed and BYOS cleanup',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const f=fixture(mode);assert.deepEqual(await f.run(sessionId),{status:'released',capacityReleased:true,receipt});assert.equal(f.charged(),false);assert.equal(f.calls.filter(x=>x==='b2_delete_file_version').length,1);assert.ok(f.calls.lastIndexOf('b2_list_file_versions')<f.calls.indexOf('db:record'));assert.ok(f.calls.indexOf('db:record')<f.calls.indexOf('db:release'));}
});
test('concrete worker refuses denied or mismatched destinations and public buckets',async()=>{
 for(const fault of ['binding','account','public','denied'] as const){const f=fixture('byos',fault);await assert.rejects(f.run(sessionId));assert.equal(f.charged(),true);assert.equal(f.calls.includes('b2_delete_file_version'),false);assert.equal(f.calls.includes('db:release'),false);if(fault==='binding'||fault==='denied')assert.deepEqual(f.calls,['db:begin']);}
});
test('concrete worker recovers lost provider and database acknowledgements without a second deletion',async()=>{
 for(const fault of ['lost-delete','lost-release'] as const){const f=fixture('talaworks_managed',fault);await assert.rejects(f.run(sessionId));if(fault==='lost-delete')assert.equal(f.charged(),true);const before=f.calls.length;assert.deepEqual(await f.run(sessionId),{status:'released',capacityReleased:true,receipt});assert.equal(f.calls.filter(x=>x==='b2_delete_file_version').length,1);assert.equal(f.calls.filter(x=>x==='capacity:released').length,1);if(fault==='lost-release')assert.deepEqual(f.calls.slice(before),['db:begin','db:release']);}
});
