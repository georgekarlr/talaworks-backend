import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createB2MultipartStore,type MultipartTarget} from '../src/storage/b2-multipart-store.ts';
import {planMultipart,partGeometry} from '../src/storage/multipart-contract.ts';
const destinationId='20000000-0000-4000-8000-000000000001',objectId='10000000-0000-4000-8000-000000000001',sessionId='30000000-0000-4000-8000-000000000001';
const providerId='4_fixture_multipart',name='fixture/'+destinationId+'/'+objectId;
const body=Buffer.alloc(5000001,19);
const target:MultipartTarget={...planMultipart(body.length),destinationId,objectId,sessionId,sha256:createHash('sha256').update(body).digest('hex'),expiresAt:Date.now()+300000};
const ref={objectId,providerId};
const intents=[1,2].map(n=>{
 const g=partGeometry(target,n),data=body.subarray(g.offset,g.offset+g.bytes);
 return {...g,sha1:createHash('sha1').update(data).digest('hex'),sha256:createHash('sha256').update(data).digest('hex')};
});
const sig=()=>new AbortController().signal;
type Fault='public'|'missing-list'|'broad'|'foreign-url'|'wrong-url-id'|'wrong-part'|'wrong-start'|'wrong-finish'|'wrong-info'|'duplicate'|'paginated'|'lost-start'|'lost-part'|'lost-finish';
function fixture(fault?:Fault){
 let state:'absent'|'start'|'upload'='absent';
 const parts=new Map<number,Record<string,unknown>>(),calls:string[]=[];
 const info=(action:'start'|'upload')=>({accountId:'account',bucketId:'bucket123',fileName:name,fileId:providerId,action,contentType:'application/octet-stream',contentLength:action==='start'?0:target.bytes,contentSha1:'none',fileInfo:{tw_session_id:sessionId,tw_sha256:target.sha256}});
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input)),method=u.pathname.split('/')[3];calls.push(method);
  assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');
  if(method==='b2_authorize_account')return Response.json({accountId:'account',authorizationToken:'account-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:'bucket123'}],namePrefix:'fixture/'+destinationId+'/',capabilities:['readFiles','writeFiles','listBuckets',...(fault==='missing-list'?[]:['listFiles']),...(fault==='broad'?['deleteFiles']:[])]}}}});
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:'bucket123',bucketType:fault==='public'?'allPublic':'allPrivate'}]});
  if(method==='b2_upload_part'){
   const h=new Headers(init?.headers),n=Number(h.get('X-Bz-Part-Number')),i=intents[n-1];
   assert.equal(h.get('Authorization'),'part-token');assert.equal(h.get('Content-Length'),String(i.bytes));assert.equal(h.get('X-Bz-Content-Sha1'),i.sha1);
   assert.deepEqual(Buffer.from(init?.body as Uint8Array),body.subarray(i.offset,i.offset+i.bytes));
   const p={fileId:providerId,partNumber:n,contentLength:i.bytes,contentSha1:i.sha1};parts.set(n,p);
   if(fault==='lost-part')throw Error('lost response');
   return Response.json(fault==='wrong-part'?{...p,contentSha1:'0'.repeat(40)}:p);
  }
  const b=JSON.parse(String(init?.body));
  if(method==='b2_list_unfinished_large_files'){
   assert.equal(b.namePrefix,name);assert.equal(b.bucketId,'bucket123');
   return Response.json({files:state==='start'?(fault==='duplicate'?[info('start'),{...info('start'),fileId:'other'}]:[info('start')]):[],nextFileId:fault==='paginated'?'next':null});
  }
  if(method==='b2_list_file_versions'){assert.equal(b.prefix,name);return Response.json({files:state==='absent'?[]:[info(state)],nextFileName:null,nextFileId:null});}
  if(method==='b2_start_large_file'){
   assert.equal(state,'absent');assert.equal(b.fileName,name);assert.deepEqual(b.fileInfo,info('start').fileInfo);state='start';
   if(fault==='lost-start')throw Error('lost response');
   return Response.json(fault==='wrong-start'?{...info('start'),fileName:'wrong'}:info('start'));
  }
  if(method==='b2_get_upload_part_url'){
   assert.equal(b.fileId,providerId);
   return Response.json({fileId:providerId,authorizationToken:'part-token',uploadUrl:'https://'+(fault==='foreign-url'?'foreign.invalid':'pod-001.backblaze.com')+'/b2api/v4/b2_upload_part/'+(fault==='wrong-url-id'?'other':providerId)+'/0037'});
  }
  if(method==='b2_list_parts'){
   assert.equal(b.fileId,providerId);
   const all=[...parts.entries()].filter(([n])=>n>=b.startPartNumber).sort((a,b)=>a[0]-b[0]);
   return Response.json({parts:all.slice(0,b.maxPartCount).map(([,p])=>p),nextPartNumber:all.length>b.maxPartCount?all[b.maxPartCount][0]:null});
  }
  if(method==='b2_finish_large_file'){
   assert.equal(state,'start');assert.deepEqual(b.partSha1Array,intents.map(i=>i.sha1));state='upload';
   if(fault==='lost-finish')throw Error('lost response');
   return Response.json(fault==='wrong-finish'?{...info('upload'),contentLength:target.bytes+1}:info('upload'));
  }
  if(method==='b2_get_file_info')return Response.json(fault==='wrong-info'?{...info('upload'),fileId:'other'}:info('upload'));
  throw Error('unexpected request');
 };
 return {store:createB2MultipartStore({destinationId,bucketId:'bucket123',keyId:'fixture-key',applicationKey:'fixture-secret',prefix:'fixture/'},http),calls,parts,setState:(s:typeof state)=>{state=s;}};
}
const write=(f:ReturnType<typeof fixture>,n:number)=>{const i=intents[n-1];return f.store.uploadPart(target,ref,i,body.subarray(i.offset,i.offset+i.bytes),sig());};
test('start, two parts, exact finish and reconciliation retain immutable provider identity',async()=>{
 const f=fixture();
 assert.deepEqual(await f.store.start(target,sig()),ref);
 assert.deepEqual(await f.store.reconcileStart(target,sig()),ref);
 await assert.rejects(f.store.start(target,sig()));
 for(const n of [1,2]){const i=intents[n-1];assert.equal((await write(f,n)).sha1,i.sha1);assert.equal((await f.store.reconcilePart(target,ref,i,sig())).sha1,i.sha1);}
 await assert.rejects(write(f,1));assert.equal(f.calls.filter(c=>c==='b2_upload_part').length,2);
 assert.deepEqual(await f.store.finish(target,ref,intents,sig()),{objectId,generation:providerId});
 assert.deepEqual(await f.store.reconcileFinished(target,ref,sig()),{objectId,generation:providerId});
 assert.equal(f.calls.filter(c=>c==='b2_start_large_file').length,1);assert.equal(f.calls.filter(c=>c==='b2_finish_large_file').length,1);
});
test('private bucket, narrow key and exact list scope are required before start',async()=>{
 for(const fault of ['public','missing-list','broad','paginated','duplicate'] as const){
  const f=fixture(fault);if(fault==='duplicate')f.setState('start');
  await assert.rejects(f.store.start(target,sig()));assert.equal(f.calls.includes('b2_start_large_file'),false);
 }
});
test('wrong origin, file ID or source hash never writes a part; bad provider evidence is unconfirmed',async()=>{
 for(const fault of ['foreign-url','wrong-url-id','wrong-part'] as const){
  const f=fixture(fault);f.setState('start');await assert.rejects(write(f,1));
  assert.equal(f.calls.filter(c=>c==='b2_upload_part').length,fault==='wrong-part'?1:0);
 }
 const f=fixture();f.setState('start');
 await assert.rejects(f.store.uploadPart(target,ref,intents[0],Buffer.alloc(intents[0].bytes),sig()));
 assert.equal(f.calls.length,0);
 await assert.rejects(f.store.reconcilePart(target,ref,intents[0],sig()));
 assert.equal(f.calls.includes('b2_upload_part'),false);
});
test('lost start, part and finish responses recover only by matching read-only evidence',async()=>{
 const a=fixture('lost-start');await assert.rejects(a.store.start(target,sig()));
 assert.deepEqual(await a.store.reconcileStart(target,sig()),ref);
 assert.equal(a.calls.filter(c=>c==='b2_start_large_file').length,1);
 const p=fixture('lost-part');p.setState('start');await assert.rejects(write(p,1));
 assert.equal((await p.store.reconcilePart(target,ref,intents[0],sig())).sha1,intents[0].sha1);
 assert.equal(p.calls.filter(c=>c==='b2_upload_part').length,1);
 const z=fixture('lost-finish');z.setState('start');await write(z,1);await write(z,2);
 await assert.rejects(z.store.finish(target,ref,intents,sig()));
 assert.deepEqual(await z.store.reconcileFinished(target,ref,sig()),{objectId,generation:providerId});
 assert.equal(z.calls.filter(c=>c==='b2_finish_large_file').length,1);
});
test('finish rejects incomplete or altered provider parts and mismatched finished generation',async()=>{
 const f=fixture();f.setState('start');await write(f,1);
 await assert.rejects(f.store.finish(target,ref,intents,sig()));await write(f,2);
 f.parts.set(2,{...f.parts.get(2),contentSha1:'0'.repeat(40)});
 await assert.rejects(f.store.finish(target,ref,intents,sig()));assert.equal(f.calls.includes('b2_finish_large_file'),false);
 const g=fixture('wrong-info');g.setState('upload');await assert.rejects(g.store.reconcileFinished(target,ref,sig()));
});
test('expired mutations and invalid transport scope fail before provider access',async()=>{
 const f=fixture();await assert.rejects(f.store.start({...target,expiresAt:1},sig()));
 await assert.rejects(f.store.start({...target,destinationId:objectId},sig()));
 await assert.rejects(f.store.start({...target,...planMultipart(10485761)},sig()));
 assert.equal(f.calls.length,0);
 f.setState('start');assert.deepEqual(await f.store.reconcileStart({...target,expiresAt:1},sig()),ref);
});

test('mismatched start and finish responses fail closed without a second mutation',async()=>{
 const a=fixture('wrong-start');await assert.rejects(a.store.start(target,sig()));
 assert.deepEqual(await a.store.reconcileStart(target,sig()),ref);
 assert.equal(a.calls.filter(c=>c==='b2_start_large_file').length,1);
 const z=fixture('wrong-finish');z.setState('start');await write(z,1);await write(z,2);
 await assert.rejects(z.store.finish(target,ref,intents,sig()));
 assert.deepEqual(await z.store.reconcileFinished(target,ref,sig()),{objectId,generation:providerId});
 assert.equal(z.calls.filter(c=>c==='b2_finish_large_file').length,1);
});
test('cancelled operations and invalid reference cannot reach the provider',async()=>{
 const f=fixture(),c=new AbortController();c.abort();
 await assert.rejects(f.store.start(target,c.signal));
 await assert.rejects(f.store.reconcileStart(target,c.signal));
 await assert.rejects(f.store.reconcilePart(target,{...ref,objectId:sessionId},intents[0],sig()));
 await assert.rejects(f.store.finish(target,ref,[intents[1],intents[0]],sig()));
 assert.equal(f.calls.length,0);
});
