import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createB2PrivateStore} from '../src/storage/b2-private-store.ts';
import {transferAttachment,transferOwnedAttachment,createTransferBodyCollector,type OwnedTransferBody,type TransferRepository,type TransferClaim} from '../src/storage/attachment-transfer.ts';
import type {PrivateObjectStore} from '../src/storage/private-object-store.ts';
const id='10000000-0000-4000-8000-000000000001',destinationId='20000000-0000-4000-8000-000000000001',reservationId='30000000-0000-4000-8000-000000000001';
const bytes=Buffer.from('%PDF-synthetic fixture');
const digest=createHash('sha256').update(bytes).digest('hex'),sha1=createHash('sha1').update(bytes).digest('hex');
const claim:TransferClaim={objectId:id,expectedBytes:bytes.length,expectedSha256:digest,expectedMime:'application/pdf',allowedMimeTypes:['application/pdf'],expiresAt:Date.now()+300000,reservationId,destinationId,draftRevision:1,attemptId:id};
const name='fixture/'+destinationId+'/'+id;
const generation='4_z_fixture';
const receipt={attachmentId:id,submissionId:id,slotId:id,revision:2,bytes:bytes.length,mime:'application/pdf'};
const config={destinationId,bucketId:'bucket123',keyId:'fixture-key',applicationKey:'fixture-secret',prefix:'fixture/'};
function fakeProvider(options:{publicBucket?:boolean;wrongGeneration?:boolean;queryForm?:boolean;unsafeUrl?:boolean;wrongHash?:boolean;overbroad?:boolean}={}){
 let writes=0;const calls:string[]=[];
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input));calls.push(u.pathname);
  assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');
  if(u.pathname.endsWith('/b2_authorize_account'))return Response.json({accountId:'account',authorizationToken:'account-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:'bucket123'}],namePrefix:'fixture/'+destinationId+'/',capabilities:['readFiles','writeFiles','listBuckets',...(options.overbroad?['deleteFiles']:[])]}}}});
  if(u.pathname.endsWith('/b2_list_buckets'))return Response.json({buckets:[{bucketId:'bucket123',bucketType:options.publicBucket?'allPublic':'allPrivate'}]});
  if(u.pathname.endsWith('/b2_get_upload_url'))return Response.json({bucketId:'bucket123',authorizationToken:'upload-token',uploadUrl:options.unsafeUrl?'https://example.invalid/b2api/v4/b2_upload_file/bucket123/token':options.queryForm?'https://pod-001.backblaze.com/b2api/v4/b2_upload_file?bucket=bucket123&cvt=token':'https://pod-001.backblaze.com/b2api/v4/b2_upload_file/bucket123/token'});
  if(u.pathname.includes('/b2_upload_file')){
   writes++;const h=new Headers(init?.headers);assert.equal(decodeURIComponent(h.get('X-Bz-File-Name')!),name);assert.equal(h.get('X-Bz-Content-Sha1'),sha1);assert.deepEqual(Buffer.from(init?.body as Uint8Array),bytes);
   return Response.json({bucketId:'bucket123',fileName:name,fileId:generation,contentLength:bytes.length,contentSha1:options.wrongHash?'0'.repeat(40):sha1,action:'upload'});
  }
  if(u.pathname.endsWith('/b2_download_file_by_id')){
   assert.equal(u.searchParams.get('fileId'),generation);
   return new Response(bytes,{headers:{'X-Bz-File-Id':options.wrongGeneration?'other':generation,'X-Bz-File-Name':encodeURIComponent(name),'Content-Length':String(bytes.length)}});
  }
  throw new Error('unexpected request');
 };
 return {store:createB2PrivateStore(config,http),calls,writes:()=>writes};
}
test('private adapter handles both documented upload URL forms and exact generation readback',async()=>{
 for(const queryForm of [false,true]){
  const f=fakeProvider({queryForm}),signal=new AbortController().signal;
  const ref=await f.store.put(claim,bytes,signal);assert.deepEqual(ref,{objectId:id,generation});
  const chunks:Uint8Array[]=[];for await(const part of f.store.reader(ref).read(id,bytes.length,signal))chunks.push(part);
  assert.deepEqual(Buffer.concat(chunks),bytes);assert.equal(f.writes(),1);
 }
});
test('public buckets, broad keys, foreign origins and wrong provider hash fail closed',async()=>{
 for(const options of [{publicBucket:true},{overbroad:true},{unsafeUrl:true},{wrongHash:true}]){
  const f=fakeProvider(options);
  await assert.rejects(f.store.put(claim,bytes,new AbortController().signal),/PRIVATE_STORAGE_UNAVAILABLE/);
  assert.equal(f.writes(),options.wrongHash?1:0);
 }
});
test('a mismatched object generation cannot be read back',async()=>{
 const f=fakeProvider({wrongGeneration:true}),signal=new AbortController().signal;
 const ref=await f.store.put(claim,bytes,signal);
 await assert.rejects(async()=>{for await(const _ of f.store.reader(ref).read(id,bytes.length,signal)){}},/PRIVATE_STORAGE_UNAVAILABLE/);
});
test('transfer records exact generation before integrity commit; failed readback or lost response never auto-retries',async()=>{
 for(const scenario of ['stored','corrupt-read','lost-write','lost-commit']){
  const calls:string[]=[];
  const repo:TransferRepository={async claim(){calls.push('claim');return claim;},async recordStored(){calls.push('stored');},async commitVerified(_claim,ref,evidence){calls.push('commit');assert.equal(ref.generation,generation);assert.equal(evidence.sha256,digest);if(scenario==='lost-commit')throw Error('unknown');return receipt;}};
  const store:PrivateObjectStore={destinationId,async put(){calls.push('put');if(scenario==='lost-write')throw Error('unknown');return {objectId:id,generation};},reader(){return {async *read(){calls.push('read');yield scenario==='corrupt-read'?Buffer.alloc(bytes.length):bytes;}};}};
  const work=transferAttachment({reservationId,expectedRevision:1,bytes},repo,store);
  if(scenario==='stored')assert.deepEqual(await work,receipt);else await assert.rejects(work,/ATTACHMENT_TRANSFER_UNCONFIRMED/);
  assert.deepEqual(calls,scenario==='lost-write'?['claim','put']:scenario==='corrupt-read'?['claim','put','stored','read']:['claim','put','stored','read','commit']);
 }
});

test('sealed collector copies mutable chunks, rejects incomplete and overflow, and never exposes bytes',()=>{
 const source=Buffer.from(bytes),collector=createTransferBodyCollector(source.length);
 collector.append(source.subarray(0,4));source.fill(0,0,4);
 collector.append(source.subarray(4));source.fill(0);
 const handle=collector.seal();assert.deepEqual(Object.keys(handle),[]);assert.ok(Object.isFrozen(handle));
 assert.throws(()=>collector.append(Buffer.of(1)));assert.throws(()=>collector.seal());
 const short=createTransferBodyCollector(2);short.append(Buffer.of(1));assert.throws(()=>short.seal());assert.throws(()=>short.append(Buffer.of(2)));
 const overflow=createTransferBodyCollector(1);assert.throws(()=>overflow.append(Buffer.of(1,2)));assert.throws(()=>overflow.seal());
 for(const n of [0,-1,1.5,10*1024*1024+1])assert.throws(()=>createTransferBodyCollector(n));
});
test('owned transfer rejects forged/replayed handles before claim; mutation of source chunks cannot change upload',async()=>{
 const source=Buffer.from(bytes),collector=createTransferBodyCollector(source.length);
 collector.append(source);const body=collector.seal();source.fill(0);
 let claims=0,entered!:()=>void,release!:()=>void;
 const started=new Promise<void>(r=>{entered=r;}),hold=new Promise<void>(r=>{release=r;});
 const repo:TransferRepository={async claim(){claims++;entered();await hold;return claim;},async recordStored(){},async commitVerified(){return receipt;}};
 const f=fakeProvider(),signal=new AbortController().signal;
 await assert.rejects(transferOwnedAttachment({reservationId,expectedRevision:1,body:Object.freeze({}) as OwnedTransferBody},repo,f.store,signal));
 assert.equal(claims,0);
 const p=transferOwnedAttachment({reservationId,expectedRevision:1,body},repo,f.store,signal);await started;
 try{
  source.fill(255);
  await assert.rejects(transferOwnedAttachment({reservationId,expectedRevision:1,body},repo,f.store,signal));
  assert.equal(claims,1);assert.equal(f.writes(),0);
 }finally{release();}
 assert.deepEqual(await p,receipt);assert.equal(f.writes(),1);
 await assert.rejects(transferOwnedAttachment({reservationId,expectedRevision:1,body},repo,f.store,signal));assert.equal(claims,1);
});
test('ordinary transfer still snapshots caller bytes and pins reservation input before asynchronous claim',async()=>{
 const source=Buffer.from(bytes),input={reservationId,expectedRevision:1,bytes:source};
 let enter!:()=>void,release!:()=>void;const started=new Promise<void>(r=>{enter=r;}),hold=new Promise<void>(r=>{release=r;});
 const repo:TransferRepository={async claim(r,v){assert.equal(r,reservationId);assert.equal(v,1);enter();await hold;return claim;},async recordStored(){},async commitVerified(){return receipt;}};
 const f=fakeProvider(),pending=transferAttachment(input,repo,f.store);await started;
 source.fill(255);input.reservationId='changed';input.expectedRevision=99;release();
 assert.deepEqual(await pending,receipt);assert.equal(f.writes(),1);
});
test('direct B2 callers retain their own defensive snapshot across async authorization',async()=>{
 const source=Buffer.from(bytes),f=fakeProvider();
 const pending=f.store.put(claim,source,new AbortController().signal);source.fill(0);
 assert.deepEqual(await pending,{objectId:id,generation});assert.equal(f.writes(),1);
});

test('an interrupted accepted write keeps its generation for recovery and the claim cannot be reused',async()=>{
 const controller=new AbortController(),calls:string[]=[];
 const repo:TransferRepository={
  async claim(){
   if(calls.includes('claim'))throw Error('already claimed');
   calls.push('claim');return claim;
  },
  async recordStored(attempt,ref){
   assert.equal(attempt.attemptId,claim.attemptId);
   assert.deepEqual(ref,{objectId:id,generation});
   calls.push('record');
  },
  async commitVerified(){calls.push('commit');return receipt;}
 };
 const storage:PrivateObjectStore={
  destinationId,
  async put(){calls.push('put');controller.abort();return {objectId:id,generation};},
  reader(){return {async *read(){calls.push('read');yield bytes;}};}
 };
 const input={reservationId,expectedRevision:1,bytes};
 await assert.rejects(transferAttachment(input,repo,storage,controller.signal),/ATTACHMENT_TRANSFER_UNCONFIRMED/);
 assert.deepEqual(calls,['claim','put','record']);
 await assert.rejects(transferAttachment(input,repo,storage),/ATTACHMENT_TRANSFER_UNCONFIRMED/);
 assert.deepEqual(calls,['claim','put','record']);
});

test('a changed allocation or stale claim stops the transfer before any private write',async()=>{
 for(const change of [{expectedBytes:bytes.length-1},{expectedSha256:'0'.repeat(64)},{draftRevision:2},{expiresAt:0},{destinationId:id}]){
  const calls:string[]=[];
  const repo:TransferRepository={
   async claim(){calls.push('claim');return {...claim,...change};},
   async recordStored(){calls.push('record');},
   async commitVerified(){calls.push('commit');return receipt;}
  };
  const storage:PrivateObjectStore={
   destinationId,
   async put(){calls.push('put');return {objectId:id,generation};},
   reader(){throw Error('unexpected read');}
  };
  await assert.rejects(transferAttachment({reservationId,expectedRevision:1,bytes},repo,storage),/ATTACHMENT_TRANSFER_UNCONFIRMED/);
  assert.deepEqual(calls,['claim']);
 }
});
