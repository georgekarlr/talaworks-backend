import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createB2PrivateStore} from '../src/storage/b2-private-store.ts';
import {transferAttachment,type TransferRepository,type TransferClaim} from '../src/storage/attachment-transfer.ts';
import {createLocalContentScanner} from '../src/storage/content-scanner-client.ts';
import type {PrivateObjectStore} from '../src/storage/private-object-store.ts';
import type {ContentScanner} from '../src/storage/staged-object-verifier.ts';
const id='10000000-0000-4000-8000-000000000001',destinationId='20000000-0000-4000-8000-000000000001',reservationId='30000000-0000-4000-8000-000000000001';
const bytes=Buffer.from('%PDF-synthetic fixture');
const digest=createHash('sha256').update(bytes).digest('hex'),sha1=createHash('sha1').update(bytes).digest('hex');
const claim:TransferClaim={objectId:id,expectedBytes:bytes.length,expectedSha256:digest,expectedMime:'application/pdf',allowedMimeTypes:['application/pdf'],expiresAt:Date.now()+300000,reservationId,destinationId,draftRevision:1,attemptId:id};
const name='fixture/'+destinationId+'/'+id;
const generation='4_z_fixture';
const clean:ContentScanner={async scan(_bytes,mime){return {status:'clean',mime};}};
const receipt={attachmentId:id,submissionId:id,slotId:id,revision:2,bytes:bytes.length,mime:'application/pdf'};
const config={destinationId,bucketId:'bucket123',keyId:'fixture-key',applicationKey:'fixture-secret',prefix:'fixture/'};
function fakeProvider(options:{publicBucket?:boolean;wrongGeneration?:boolean;queryForm?:boolean;unsafeUrl?:boolean;wrongHash?:boolean;overbroad?:boolean}={}){
 let writes=0;const calls:string[]=[];
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input));calls.push(u.pathname);
  assert.equal(init?.redirect,'error');assert.equal(init?.cache,'no-store');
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
test('transfer records exact generation before scan/commit; failed scan or lost response never auto-retries',async()=>{
 for(const scenario of ['clean','rejected','lost-write','lost-commit']){
  const calls:string[]=[];
  const repo:TransferRepository={async claim(){calls.push('claim');return claim;},async recordStored(){calls.push('stored');},async commitVerified(_claim,ref,evidence){calls.push('commit');assert.equal(ref.generation,generation);assert.equal(evidence.sha256,digest);if(scenario==='lost-commit')throw Error('unknown');return receipt;}};
  const store:PrivateObjectStore={destinationId,async put(){calls.push('put');if(scenario==='lost-write')throw Error('unknown');return {objectId:id,generation};},reader(){return {async *read(){calls.push('read');yield bytes;}};}};
  const scanner:ContentScanner={async scan(_bytes,mime){calls.push('scan');return scenario==='rejected'?{status:'rejected'}:{status:'clean',mime};}};
  const work=transferAttachment({reservationId,expectedRevision:1,bytes},repo,store,scanner);
  if(scenario==='clean')assert.deepEqual(await work,receipt);else await assert.rejects(work,/ATTACHMENT_TRANSFER_UNCONFIRMED/);
  assert.deepEqual(calls,scenario==='lost-write'?['claim','put']:scenario==='rejected'?['claim','put','stored','read','scan']:['claim','put','stored','read','scan','commit']);
 }
});
test('scanner client requires digest-bound structural and malware results; unknown fails closed',async()=>{
 for(const variant of ['clean','wrong-digest','wrong-mime','unknown','unavailable']){
  const scanner=createLocalContentScanner({port:3322,token:'a'.repeat(43)},async(input,init)=>{
   assert.equal(String(input),'http://127.0.0.1:3322/v1/scan');assert.equal(init?.redirect,'error');
   const h=new Headers(init?.headers);assert.equal(h.get('X-Content-Sha256'),digest);
   if(variant==='unavailable')return new Response(null,{status:503});
   return Response.json({status:'clean',sha256:variant==='wrong-digest'?'x':digest,bytes:bytes.length,mime:variant==='wrong-mime'?'image/png':'application/pdf',structuralValidation:'passed',malwareScan:variant==='unknown'?'unknown':'clean'});
  });
  const r=await scanner.scan(bytes,'application/pdf',new AbortController().signal);
  assert.equal(r.status,variant==='clean'?'clean':'unknown');
 }
});
