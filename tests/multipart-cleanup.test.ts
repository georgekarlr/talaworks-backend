import test from 'node:test';
import assert from 'node:assert/strict';
import {createB2MultipartCleanupStore} from '../src/storage/b2-multipart-cleanup-store.ts';
import {parseCleanupWork,reconcileMultipartCleanup,type CleanupWork,type MultipartCleanupRepository} from '../src/storage/multipart-cleanup.ts';
import {createMultipartCleanupRepository} from '../src/storage/multipart-cleanup-repository.ts';
import {planMultipart} from '../src/storage/multipart-contract.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const destinationId=uid(1),sessionId=uid(2),objectId=uid(3),transferAttemptId=uid(4),cleanupKey=uid(5),providerId='fixture-b2-id',fingerprint='a'.repeat(64);
const target={...planMultipart(5000001),destinationId,sessionId,objectId,sha256:'b'.repeat(64),expiresAt:1};
const name='fixture/'+destinationId+'/'+objectId;
const work:CleanupWork={action:'cancel',cleanupKind:'cancel',cleanupKey,providerId,transferAttemptId,fingerprint,mode:'talaworks_managed',target};
const sig=()=>new AbortController().signal;
function fixture(initial:'start'|'upload'|'absent',fault?:string){
 let state=initial;const calls:string[]=[];
 const row=()=>({accountId:'account',bucketId:'bucket123',fileName:fault==='suffix'?name+'extra':name,fileId:fault==='foreign-id'?'other':providerId,action:state,contentType:'application/octet-stream',contentLength:state==='start'?0:target.bytes,contentSha1:'none',fileInfo:{tw_session_id:fault==='wrong-session'?uid(99):sessionId,tw_sha256:target.sha256}});
 const http:typeof fetch=async(input,init)=>{
  const method=new URL(String(input)).pathname.split('/')[3];calls.push(method);
  assert.equal(init?.redirect,'error');assert.equal(init?.cache,'no-store');
  if(method==='b2_authorize_account')return Response.json({accountId:'account',authorizationToken:'token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:'bucket123'}],namePrefix:'fixture/'+destinationId+'/',capabilities:['listFiles','deleteFiles','listBuckets',...(fault==='no-write'?[]:['writeFiles']),...(fault==='broad'?['bypassGovernance']:[])]}}}});
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:'bucket123',bucketType:fault==='public'?'allPublic':'allPrivate'}]});
  const b=JSON.parse(String(init?.body));
  if(method==='b2_list_unfinished_large_files'){assert.equal(b.namePrefix,name);return Response.json({files:state==='start'?[row()]:[],nextFileId:fault==='paginated'?'next':null});}
  if(method==='b2_list_file_versions'){assert.equal(b.prefix,name);return Response.json({files:state==='absent'?[]:fault==='duplicate'?[row(),row()]:[row()],nextFileName:null,nextFileId:null});}
  if(method==='b2_cancel_large_file'||method==='b2_delete_file_version'){
   assert.equal(b.fileId,providerId);assert.equal(state,method==='b2_cancel_large_file'?'start':'upload');if(method==='b2_delete_file_version')assert.equal(b.fileName,name);
   if(fault!=='still-present')state='absent';
   if(fault==='lost')throw Error('lost response');
   return Response.json({accountId:'account',bucketId:'bucket123',fileId:fault==='wrong-ack'?'other':providerId,fileName:name});
  }
  throw Error('unexpected request');
 };
 return {store:createB2MultipartCleanupStore({destinationId,bucketId:'bucket123',prefix:'fixture/',keyId:'key',applicationKey:'secret'},http),calls};
}
test('exact cancellation and final deletion require verified absence',async()=>{
 for(const [state,kind,method] of [['start','cancel','b2_cancel_large_file'],['upload','delete','b2_delete_file_version']] as const){
  const f=fixture(state);
  assert.equal(await f.store.remove(target,providerId,kind,sig()),'verified_absent');
  assert.equal(f.calls.filter(c=>c===method).length,1);
  assert.equal(await f.store.verifyAbsent(target,providerId,sig()),'verified_absent');
  assert.equal(f.calls.filter(c=>c===method).length,1);
 }
});
test('ambiguity, scope mismatch and broad credentials cannot cause removal',async()=>{
 for(const fault of ['suffix','foreign-id','wrong-session','no-write','broad','public','paginated','duplicate']){
  const f=fixture('start',fault);
  assert.equal(await f.store.remove(target,providerId,'cancel',sig()),'unknown');
  assert.ok(!f.calls.includes('b2_cancel_large_file'));
 }
 const f=fixture('upload');assert.equal(await f.store.remove(target,providerId,'cancel',sig()),'unknown');assert.ok(!f.calls.includes('b2_cancel_large_file'));
});
test('lost or mismatched removal responses are unknown; subsequent absence check never mutates',async()=>{
 for(const fault of ['lost','wrong-ack','still-present']){
  const f=fixture('start',fault);
  assert.equal(await f.store.remove(target,providerId,'cancel',sig()),'unknown');
  assert.equal(await f.store.verifyAbsent(target,providerId,sig()),fault==='still-present'?'unknown':'verified_absent');
  assert.equal(f.calls.filter(c=>c==='b2_cancel_large_file').length,1);
 }
});
test('unknown start observation never authorizes removal or capacity release',async()=>{
 const f=fixture('start');let records=0;
 const repo:MultipartCleanupRepository={async begin(){return {...work,action:'recovery_required',cleanupKey:null,cleanupKind:null,providerId:null};},async recordAbsent(){records++;throw Error();}};
 assert.deepEqual(await reconcileMultipartCleanup(sessionId,repo,f.store,sig()),{status:'recovery_required',observation:'unfinished',capacityReleased:false});
 assert.equal(records,0);assert.ok(!f.calls.includes('b2_cancel_large_file'));
});
test('acknowledged freeze permits one mutation; replay records absence only and retains capacity',async()=>{
 const f=fixture('start','lost');let begun=false,recorded=false;
 const repo:MultipartCleanupRepository={async begin(){const action=recorded?'confirmed':begun?'verify_absence':'cancel';begun=true;return {...work,action};},async recordAbsent(w){assert.equal(w.cleanupKey,cleanupKey);recorded=true;return {...w,action:'confirmed'};}};
 await assert.rejects(reconcileMultipartCleanup(sessionId,repo,f.store,sig()));
 assert.deepEqual(await reconcileMultipartCleanup(sessionId,repo,f.store,sig()),{status:'verified_absent',capacityReleased:false});
 assert.deepEqual(await reconcileMultipartCleanup(sessionId,repo,f.store,sig()),{status:'verified_absent',capacityReleased:false});
 assert.equal(f.calls.filter(c=>c==='b2_cancel_large_file').length,1);
});
test('rejected transaction and malformed intent fail before provider access',async()=>{
 const f=fixture('start');const repo:MultipartCleanupRepository={async begin(){throw Error('unknown commit');},async recordAbsent(){throw Error();}};
 await assert.rejects(reconcileMultipartCleanup(sessionId,repo,f.store,sig()));assert.equal(f.calls.length,0);
 for(const bad of [{...work,cleanupKey:null},{...work,cleanupKind:'delete'},{...work,providerId:null},{...work,extra:true}])assert.throws(()=>parseCleanupWork(bad));
});
test('cleanup repository pins binding and waits for transaction commit',async()=>{
 let lose=true,wrong=false;const calls:string[]=[];
 const pool:TransferPool={async connect(){return {async query(sql,args){calls.push(sql);if(sql==='COMMIT'&&lose){lose=false;throw Error('lost commit');}if(sql.includes('multipart_begin_cleanup'))return {rows:[{value:{...work,fingerprint:wrong?'c'.repeat(64):fingerprint}}]};if(sql.includes('multipart_record_cleanup_absent')){assert.deepEqual(args,[sessionId,cleanupKey,transferAttemptId,objectId,destinationId,fingerprint,'talaworks_managed',providerId,'cancel']);return {rows:[{value:{...work,action:'confirmed'}}]};}return {rows:[]};},release(){}};}};
 const repo=createMultipartCleanupRepository(pool,{destinationId,fingerprint,mode:'talaworks_managed'});
 await assert.rejects(repo.begin(sessionId));assert.ok(calls.includes('ROLLBACK'));wrong=true;await assert.rejects(repo.begin(sessionId));wrong=false;
 const w=await repo.begin(sessionId);assert.equal((await repo.recordAbsent(w)).action,'confirmed');assert.ok(calls.includes('SET LOCAL ROLE tw_attachment_cleanup'));
});
