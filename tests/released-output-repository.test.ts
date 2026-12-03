import test from 'node:test';
import assert from 'node:assert/strict';
import {withVerifiedDownload} from '../src/storage/verified-download-spool.ts';
import {createHash} from 'node:crypto';
import {createReleasedOutputRepository,parseReleasedOutputs,parseReleasedOutputPage} from '../src/storage/released-output-repository.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
import type {PrivateObjectStore} from '../src/storage/private-object-store.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submissionId=uid(1),attachmentId=uid(2),destinationId=uid(3),objectId=uid(4),slotId=uid(5);
const data=Buffer.from('approved output'),item={attachmentId,slotId,label:'Approved document',bytes:data.length,mime:'text/plain',available:true};
const target={submissionId,attachmentId,destinationId,objectId,generation:'fixture-generation',bytes:data.length,sha256:createHash('sha256').update(data).digest('hex'),mime:'text/plain'};
function fixture(targets:unknown[]){
 const calls:string[]=[];let verifications=0,reads=0;
 const pool:TransferPool={async connect(){return {async query(sql){calls.push(sql);return {rows:sql.includes('attachment_bind_runtime')?[{ready:true}]:(sql.includes('service_output_read_target')||sql.includes('service_released_output_target'))?[{value:targets.shift()}]:sql.includes('service_released_output_page')?[{value:{submissionId,items:[item],nextCursor:null}}]:sql.includes('released_output_list')?[{value:{submissionId,items:[item]}}]:[]};},release(){}};}};
 const repo=createReleasedOutputRepository(pool,async()=>{verifications++;return {principalId:uid(6),sessionId:uid(7)};},submissionId,[{destinationId,mode:'talaworks_managed',fingerprint:'a'.repeat(64)}]);
 const store:PrivateObjectStore={destinationId,async put(){throw Error();},reader(ref){assert.equal(ref.generation,target.generation);return {async *read(){reads++;yield data;}};}};
 return {repo,calls,store,verifications:()=>verifications,reads:()=>reads};
}
test('safe list rejects provider coordinates, duplicates and wrong scope',()=>{
 assert.deepEqual(parseReleasedOutputs({submissionId,items:[item]},submissionId),{submissionId,items:[item]});
 for(const bad of [{submissionId:uid(9),items:[item]},{submissionId,items:[item,item]},{submissionId,items:[{...item,objectId}]}])assert.throws(()=>parseReleasedOutputs(bad,submissionId));
});
test('output download checks actor and target twice and returns verified bytes',async()=>{
 const f=fixture([target,target]);assert.deepEqual(await f.repo.list(),{submissionId,items:[item]});
 const result=await f.repo.read(attachmentId,()=>f.store,new AbortController().signal);
 assert.deepEqual(result.bytes,data);assert.equal(f.verifications(),3);assert.equal(f.reads(),1);
 assert.equal(f.calls.filter(x=>x.includes('service_output_read_target')).length,2);
 assert.equal(f.calls.some(x=>x.includes('service_attachment_read_target')),false);
});
test('denial, wrong destination or changed target never returns bytes',async()=>{
 for(const targets of [[null],[{...target,destinationId:uid(9)}],[target,{...target,generation:'different'}],[{...target,sha256:'a'.repeat(64)}]]){
  const f=fixture(targets);await assert.rejects(f.repo.read(attachmentId,()=>f.store,new AbortController().signal));
  if(targets.length===0)assert.ok(f.reads()<=1);
 }
});

test('released page wrapper validates projection and uses separately scoped download target twice',async()=>{
 const f=fixture([target,target]),request={submissionId,after:null,limit:1};
 const page={submissionId,items:[item],nextCursor:null};
 assert.deepEqual(await f.repo.page(null,1),page);
 assert.deepEqual(parseReleasedOutputPage(page,request),page);
 for(const bad of [{...page,submissionId:uid(9)},{...page,items:[item,item]},{...page,nextCursor:uid(9)},{...page,items:[{...item,objectId}]},{...page,items:[{...item,available:undefined}]}])assert.throws(()=>parseReleasedOutputPage(bad,request));
 assert.throws(()=>parseReleasedOutputPage(page,{...request,after:attachmentId}));
 assert.deepEqual((await f.repo.read(attachmentId,()=>f.store,new AbortController().signal,true)).bytes,data);
 assert.equal(f.calls.filter(x=>x.includes('service_released_output_target')).length,2);
 assert.equal(f.calls.some(x=>x.includes('service_output_read_target')),false);
});

test('spooled released output uses the same narrow target wrapper and rechecks current access',async()=>{
 const f=fixture([target,target]);
 const result=await withVerifiedDownload(()=>f.repo.downloadTarget(attachmentId,true),()=>f.store,new AbortController().signal,async download=>{
  const chunks:Uint8Array[]=[];
  for await(const chunk of download.chunks)chunks.push(chunk);
  return Buffer.concat(chunks);
 });
 assert.deepEqual(result,data);
 assert.equal(f.verifications(),2);assert.equal(f.reads(),1);
 assert.equal(f.calls.filter(x=>x.includes('service_released_output_target')).length,2);
 const denied=fixture([target,null]);let delivered=false;
 await assert.rejects(withVerifiedDownload(()=>denied.repo.downloadTarget(attachmentId,true),()=>denied.store,new AbortController().signal,async()=>{delivered=true;}));
 assert.equal(delivered,false);
});
