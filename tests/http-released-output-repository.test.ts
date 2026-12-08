import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createHttpReleasedOutputRepository} from '../src/storage/http-released-output-repository.ts';
import type {ReleasedOutputHttpOperation} from '../src/storage/attachment-http-identity.ts';
import type {PrivateObjectStore} from '../src/storage/private-object-store.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submissionId=uid(1),attachmentId=uid(2),destinationId=uid(3),objectId=uid(4),slotId=uid(5),actor={principalId:uid(6),sessionId:uid(7)};
const data=Buffer.from('approved output'),item={attachmentId,slotId,label:'Approved document',bytes:data.length,mime:'text/plain',available:true};
const target={submissionId,attachmentId,destinationId,objectId,generation:'fixture-generation',bytes:data.length,sha256:createHash('sha256').update(data).digest('hex'),mime:'text/plain'};
const page={submissionId,items:[item],nextCursor:null};
const manifest=[{destinationId,mode:'talaworks_managed' as const,fingerprint:'a'.repeat(64)}];
function fixture(targets:unknown[]=[target,target],pageValue:unknown=page){
 const calls:{op:ReleasedOutputHttpOperation;args:Record<string,unknown>}[]=[];let checks=0,reads=0,changeAt=0;
 const repo=createHttpReleasedOutputRepository({async releasedOutput(op,args){calls.push({op,args});return op==='page'?pageValue:targets.shift();}},async()=>{checks++;return checks===changeAt?{...actor,sessionId:uid(99)}:actor;},submissionId,manifest);
 const store:PrivateObjectStore={destinationId,async put(){throw Error();},reader(ref){assert.equal(ref.generation,target.generation);return {async *read(){reads++;yield data;}};}};
 return {repo,calls,store,reads:()=>reads,changeAt:(n:number)=>{changeAt=n;}};
}
test('released page and target are exact scoped RPCs; verified bytes require two checks',async()=>{
 const f=fixture(),scope={p_actor:actor.principalId,p_session:actor.sessionId,p_manifest:manifest,p_submission:submissionId};
 assert.deepEqual(await f.repo.page(null,1),page);
 assert.deepEqual((await f.repo.read(attachmentId,()=>f.store,new AbortController().signal)).bytes,data);
 assert.deepEqual(f.calls,[{op:'page',args:{...scope,p_after:null,p_limit:1}},{op:'target',args:{...scope,p_attachment:attachmentId}},{op:'target',args:{...scope,p_attachment:attachmentId}}]);
 assert.equal(f.reads(),1);
});
test('rejects wrong cursor, extra metadata and malformed pages before display',async()=>{
 for(const bad of [{...page,items:[{...item,objectId}]},{...page,items:[item,item]},{...page,nextCursor:uid(9)},{...page,submissionId:uid(9)}]){
  const f=fixture([],bad);await assert.rejects(f.repo.page(null,1));
 }
 const f=fixture();await assert.rejects(f.repo.page(null,101));await assert.rejects(f.repo.page('bad',1));assert.equal(f.calls.length,0);
});
test('denial, changed generation, changed actor, corrupt bytes and foreign destination never deliver',async()=>{
 for(const targets of [[null],[{...target,destinationId:uid(99)}],[{...target,filename:'hidden'}],[target,{...target,generation:'other'}],[{...target,sha256:'b'.repeat(64)}]]){
  const f=fixture(targets);await assert.rejects(f.repo.read(attachmentId,()=>f.store,new AbortController().signal));
 }
 const f=fixture();f.changeAt(2);await assert.rejects(f.repo.read(attachmentId,()=>f.store,new AbortController().signal));assert.equal(f.calls.length,1);
});
test('rejects duplicate and invalid bindings',()=>{
 for(const m of [[],[manifest[0],manifest[0]],[{...manifest[0],fingerprint:'bad'}]])assert.throws(()=>createHttpReleasedOutputRepository({releasedOutput:async()=>null},async()=>actor,submissionId,m));
});
