import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer,type IncomingMessage,type ServerResponse} from 'node:http';
import {createHash} from 'node:crypto';
import {createB2PrivateStore,createB2RemovalStore,verifyManagedDestination,verifyRemovalDestination} from '../src/storage/b2-private-store.ts';
import {reconcileAttachmentRemoval} from '../src/storage/attachment-cleanup.ts';
import {transferAttachment,type TransferClaim,type TransferRepository} from '../src/storage/attachment-transfer.ts';
import type {ContentScanner} from '../src/storage/staged-object-verifier.ts';

// Stateful protocol fixture only. No provider credentials, DNS or external HTTP.
// The injected transport accepts only exact synthetic B2 origins and maps them
// to a dedicated random-port loopback HTTP server. Runtime defaults unchanged.
const destinationId='20000000-0000-4000-8000-000000000001';
const objectId='10000000-0000-4000-8000-000000000001';
const reservationId='30000000-0000-4000-8000-000000000001';
const name='fixture/'+destinationId+'/'+objectId;
const generation='4_z_fixture';
const bucketId='fixture-bucket',accountId='fixture-account';
const bytes=Buffer.from('TalaWorks benign integration fixture\n');
const sha256=createHash('sha256').update(bytes).digest('hex');
const sha1=createHash('sha1').update(bytes).digest('hex');
const config={destinationId,bucketId,prefix:'fixture/',expectedAccountId:accountId};
const transfer={...config,keyId:'transfer',applicationKey:'fixture-transfer-secret'};
const cleanup={...config,keyId:'cleanup',applicationKey:'fixture-cleanup-secret'};
const target={reservationId,cleanupKey:reservationId,destinationId,objectId,generation};
const signal=()=>AbortSignal.timeout(10000);
const api='https://api001.backblazeb2.com',download='https://f001.backblazeb2.com',pod='https://pod-001.backblaze.com',auth='https://api.backblazeb2.com';
type Mode='normal'|'redirect'|'ambiguous-delete'|'unexpected-version'|'unfinished'|'malformed-scope'|'duplicate-scope'|'malformed-account'|'truncated-download';
async function fixture(mode:Mode,work:(f:{http:typeof fetch;calls:string[];writes:()=>number;deletes:()=>number;present:()=>boolean})=>Promise<void>){
 let stored:Buffer|undefined,writes=0,deletes=0;
 const calls:string[]=[],faults:unknown[]=[];
 async function handle(req:IncomingMessage,res:ServerResponse){
  const u=new URL(req.url??'/', 'http://127.0.0.1'),method=u.pathname.split('/')[3],origin=req.headers['x-fixture-origin'];
  const parts:Buffer[]=[];let length=0;
  for await(const chunk of req){length+=chunk.length;assert.ok(length<=65536);parts.push(chunk);}
  const body=Buffer.concat(parts),h=req.headers;
  const json=(x:unknown,status=200)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(x));};
  calls.push(method);
  if(method==='b2_authorize_account'){
   assert.equal(origin,auth);assert.equal(req.method,'GET');
   const which=Buffer.from(String(h.authorization).slice(6),'base64').toString();
   assert.ok(which==='transfer:fixture-transfer-secret'||which==='cleanup:fixture-cleanup-secret');
   const isCleanup=which.startsWith('cleanup:');
   const caps:unknown[]=isCleanup?['listBuckets','listFiles','deleteFiles']:['listBuckets','readFiles','writeFiles'];
   if(mode==='malformed-scope')caps.push([isCleanup?'listFiles':'readFiles']);
   if(mode==='duplicate-scope')caps.push('listBuckets');
   return json({accountId:mode==='malformed-account'?123:accountId,authorizationToken:isCleanup?'cleanup-token':'transfer-token',apiInfo:{storageApi:{apiUrl:api,downloadUrl:download,allowed:{buckets:[{id:bucketId}],namePrefix:'fixture/'+destinationId+'/',capabilities:caps}}}});
  }
  if(method==='b2_list_buckets'){
   assert.equal(origin,api);assert.ok(['transfer-token','cleanup-token'].includes(String(h.authorization)));
   assert.deepEqual(JSON.parse(body.toString()),{accountId,bucketId});
   return json({buckets:[{bucketId,bucketType:'allPrivate'}]});
  }
  if(method==='b2_get_upload_url'){
   assert.equal(origin,api);assert.equal(h.authorization,'transfer-token');
   assert.deepEqual(JSON.parse(body.toString()),{bucketId});
   return json({bucketId,authorizationToken:'upload-token',uploadUrl:pod+'/b2api/v4/b2_upload_file?bucket='+bucketId+'&cvt=fixture'});
  }
  if(method==='b2_upload_file'){
   assert.equal(origin,pod);assert.equal(h.authorization,'upload-token');assert.equal(req.method,'POST');
   assert.equal(decodeURIComponent(String(h['x-bz-file-name'])),name);assert.equal(h['x-bz-content-sha1'],sha1);
   assert.equal(h['content-length'],String(bytes.length));assert.deepEqual(body,bytes);
   writes++;stored=body;
   if(mode==='redirect'){res.writeHead(307,{Location:'/redirect-trap'});return res.end();}
   return json({bucketId,fileName:name,fileId:generation,contentLength:body.length,contentSha1:sha1,action:'upload'});
  }
  if(method==='b2_download_file_by_id'){
   assert.equal(origin,download);assert.equal(h.authorization,'transfer-token');assert.equal(u.searchParams.get('fileId'),generation);
   assert.ok(stored);
   res.writeHead(200,{'X-Bz-File-Id':generation,'X-Bz-File-Name':encodeURIComponent(name),'Content-Length':String(bytes.length)});
   if(mode==='truncated-download'){res.write(stored.subarray(0,3));return res.destroy();}
   return res.end(stored);
  }
  assert.equal(origin,api);assert.equal(h.authorization,'cleanup-token');
  const p=JSON.parse(body.toString());
  if(method==='b2_list_file_versions'){
   assert.deepEqual(p,{bucketId,prefix:name,maxFileCount:10});
   const file={bucketId,fileName:name,fileId:generation,action:'upload'};
   return json({files:stored?(mode==='unexpected-version'?[file,{...file,fileId:'another-generation'}]:[file]):[],nextFileName:null,nextFileId:null});
  }
  if(method==='b2_list_unfinished_large_files'){
   assert.deepEqual(p,{bucketId,namePrefix:name,maxFileCount:10});
   return json({files:mode==='unfinished'?[{fileName:name}]:[],nextFileId:null});
  }
  if(method==='b2_delete_file_version'){
   assert.deepEqual(p,{fileName:name,fileId:generation});deletes++;stored=undefined;
   if(mode==='ambiguous-delete')return res.destroy();
   return json({fileName:name,fileId:generation});
  }
  throw Error('Unexpected fixture endpoint');
 }
 const server=createServer((req,res)=>{handle(req,res).catch(e=>{faults.push(e);res.destroy();});});
 await new Promise<void>((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
 try{
  const address=server.address();assert.ok(address&&typeof address!=='string');
  const http:typeof fetch=(input,init)=>{
   const u=new URL(String(input));assert.ok([api,download,pod,auth].includes(u.origin));
   assert.equal(init?.redirect,'error');assert.equal(init?.cache,'no-store');
   const headers=new Headers(init?.headers);headers.set('x-fixture-origin',u.origin);
   return fetch('http://127.0.0.1:'+address.port+u.pathname+u.search,{...init,headers});
  };
  await work({http,calls,writes:()=>writes,deletes:()=>deletes,present:()=>!!stored});
  assert.deepEqual(faults,[]);
 }finally{server.closeAllConnections();await new Promise<void>(resolve=>server.close(()=>resolve()));}
}
const claim=():TransferClaim=>({objectId,destinationId,reservationId,attemptId:objectId,draftRevision:1,expectedBytes:bytes.length,expectedSha256:sha256,expectedMime:'text/plain',allowedMimeTypes:['text/plain'],expiresAt:Date.now()+60000});
test('B2 wire fixture: scoped transfer, streamed generation read and independently verified cleanup',async()=>{
 await fixture('normal',async f=>{
  await verifyManagedDestination(transfer,signal(),f.http);await verifyRemovalDestination(cleanup,signal(),f.http);
  const store=createB2PrivateStore(transfer,f.http),remover=createB2RemovalStore(cleanup,f.http);
  const events:string[]=[];
  const receipt={attachmentId:objectId,submissionId:reservationId,slotId:objectId,revision:2,bytes:bytes.length,mime:'text/plain'};
  const repo:TransferRepository={
   async claim(){events.push('claim');return claim();},
   async recordStored(_c,ref){assert.deepEqual(ref,{objectId,generation});events.push('record');},
   async commitVerified(_c,ref,e){assert.equal(ref.generation,generation);assert.equal(e.sha256,sha256);events.push('commit');return receipt;},
  };
  // Explicit synthetic scanner verdict; not malware or provider certification.
  const scanner:ContentScanner={async scan(data,mime){assert.deepEqual(Buffer.from(data),bytes);events.push('scan');return {status:'clean',mime};}};
  assert.deepEqual(await transferAttachment({reservationId,expectedRevision:1,bytes},repo,store,scanner,signal()),receipt);
  assert.deepEqual(events,['claim','record','scan','commit']);assert.equal(f.writes(),1);assert.ok(f.present());
  let finished=0;
  const cleanupRepo={async target(){return target;},async finish(t:typeof target){assert.deepEqual(t,target);assert.ok(!f.present());finished++;}};
  assert.deepEqual(await reconcileAttachmentRemoval(reservationId,cleanupRepo,()=>remover,signal()),{status:'released'});
  assert.equal(finished,1);assert.equal(f.deletes(),1);assert.equal(f.calls.filter(x=>x==='b2_list_file_versions').length,2);
 });
});
test('B2 wire fixture: malformed provider authorization rejected before object operations',async()=>{
 for(const mode of ['malformed-scope','duplicate-scope','malformed-account'] as const)await fixture(mode,async f=>{
  const unpinned={...transfer,expectedAccountId:undefined};
  await assert.rejects(verifyManagedDestination(unpinned,signal(),f.http),/PRIVATE_STORAGE_UNAVAILABLE/);
  await assert.rejects(verifyRemovalDestination({...cleanup,expectedAccountId:undefined},signal(),f.http),/PRIVATE_STORAGE_UNAVAILABLE/);
  assert.equal(f.writes(),0);assert.equal(f.deletes(),0);assert.ok(f.calls.every(x=>x==='b2_authorize_account'));
 });
});
test('B2 wire fixture: uncertain deletion, unexpected versions and unfinished uploads never release quota',async()=>{
 for(const mode of ['ambiguous-delete','unexpected-version','unfinished'] as const)await fixture(mode,async f=>{
  const store=createB2PrivateStore(transfer,f.http),remover=createB2RemovalStore(cleanup,f.http);
  await store.put(claim(),bytes,signal());let finished=0;
  const repo={async target(){return target;},async finish(){finished++;}};
  await assert.rejects(reconcileAttachmentRemoval(reservationId,repo,()=>remover,signal()),/ATTACHMENT_CLEANUP_UNCONFIRMED/);
  assert.equal(finished,0);assert.equal(f.deletes(),mode==='ambiguous-delete'?1:0);
  if(mode==='ambiguous-delete'){
   assert.ok(!f.present());
   assert.deepEqual(await reconcileAttachmentRemoval(reservationId,repo,()=>remover,signal()),{status:'released'});
   assert.equal(finished,1);assert.equal(f.deletes(),1);
  }
 });
});
test('B2 wire fixture: redirect and interrupted download fail without repeat upload',async()=>{
 await fixture('redirect',async f=>{
  await assert.rejects(createB2PrivateStore(transfer,f.http).put(claim(),bytes,signal()),/PRIVATE_STORAGE_UNAVAILABLE/);
  assert.equal(f.writes(),1);assert.ok(f.present());assert.ok(!f.calls.includes('redirect-trap'));
 });
 await fixture('truncated-download',async f=>{
  const store=createB2PrivateStore(transfer,f.http),ref=await store.put(claim(),bytes,signal());
  await assert.rejects(async()=>{for await(const _ of store.reader(ref).read(objectId,bytes.length,signal())){}},/PRIVATE_STORAGE_UNAVAILABLE/);
  assert.equal(f.writes(),1);
 });
});
