import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createMultipartReadback} from '../src/storage/multipart-readback.ts';
import type {MultipartScope,MultipartWork} from '../src/storage/multipart-orchestrator.ts';
import {planMultipart} from '../src/storage/multipart-contract.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope:MultipartScope={submissionId:id(1),draftId:null,reservationId:id(2),caseRevision:1,revision:1};
const sessionId=id(3),objectId=id(4),destinationId=id(5),transferAttemptId=id(6),generation='fixture-generation',fingerprint='a'.repeat(64);
const data=Buffer.alloc(5000001,9),g=planMultipart(data.length),sha256=createHash('sha256').update(data).digest('hex');
const target={...g,sessionId,objectId,destinationId,sha256,expiresAt:200};
const good:MultipartWork={action:'status',progress:{...g,sessionId,state:'finalize_pending',confirmedParts:g.partCount,confirmedBytes:g.bytes,pendingPart:null},target,transferAttemptId,fingerprint,mode:'talaworks_managed',providerId:generation,partAttemptId:null,intents:[],finished:true};
const signal=()=>new AbortController().signal;
function fixture(){
 let calls=0,reads=0,time=100,first=good,second=good,failSecond=false,storeId=destinationId;
 let chunks:()=>AsyncIterable<Uint8Array>=async function*(){yield data.subarray(0,2000000);yield data.subarray(2000000);};
 const run=createMultipartReadback({async status(s,session){assert.deepEqual(s,scope);assert.equal(session,sessionId);calls++;if(calls===2&&failSecond)throw Error('revoked');return calls===1?first:second;}},(d,m,f)=>{assert.equal(d,destinationId);assert.equal(m,'talaworks_managed');assert.equal(f,fingerprint);return {destinationId:storeId,reader(ref){assert.deepEqual(ref,{objectId,generation});return {read(o,b){assert.equal(o,objectId);assert.equal(b,data.length);reads++;return chunks();}};}};},()=>time);
 return {run,calls:()=>calls,reads:()=>reads,setFirst:(v:MultipartWork)=>{first=v;},setSecond:(v:MultipartWork)=>{second=v;},revoke:()=>{failSecond=true;},setTime:(v:number)=>{time=v;},setStore:(v:string)=>{storeId=v;},setChunks:(v:typeof chunks)=>{chunks=v;}};
}
test('pins exact generation and physical binding, hashes all bytes, then reauthorizes',async()=>{
 const f=fixture();const e=await f.run(scope,sessionId,signal());
 assert.deepEqual(e,{scope,sessionId,transferAttemptId,destinationId,mode:'talaworks_managed',fingerprint,objectId,generation,bytes:data.length,sha256,expiresAt:200});
 assert.equal(f.calls(),2);assert.equal(f.reads(),1);assert.notEqual(e.scope,scope);assert.equal('committed' in e,false);
});
test('unfinished, malformed, mismatched or expired targets never open storage',async()=>{
 for(const bad of [{...good,finished:false},{...good,target:{...target,sessionId:id(99)}},{...good,providerId:null},{...good,target:{...target,expiresAt:100}},{...good,action:'finished' as const}]){
  const f=fixture();f.setFirst(bad);await assert.rejects(f.run(scope,sessionId,signal()),/MULTIPART_READBACK_UNCONFIRMED/);assert.equal(f.reads(),0);
 }
 const f=fixture();f.setStore(id(99));await assert.rejects(f.run(scope,sessionId,signal()));assert.equal(f.reads(),0);
});
test('short, long, corrupted and interrupted reads yield no evidence',async()=>{
 for(const bad of [async function*(){yield data.subarray(1);},async function*(){yield data;yield Buffer.from([0]);},async function*(){yield Buffer.alloc(data.length,8);},async function*(){yield data;throw Error('provider failure');}]){
  const f=fixture();f.setChunks(bad);await assert.rejects(f.run(scope,sessionId,signal()),/MULTIPART_READBACK_UNCONFIRMED/);assert.equal(f.calls(),1);
 }
});
test('second authorization failure or binding drift discards even correct bytes',async()=>{
 const f=fixture();f.revoke();await assert.rejects(f.run(scope,sessionId,signal()));assert.equal(f.calls(),2);
 for(const changed of [{...good,providerId:'another-generation'},{...good,fingerprint:'b'.repeat(64)},{...good,transferAttemptId:id(98)},{...good,target:{...target,expiresAt:201}},{...good,finished:false}]){
  const v=fixture();v.setSecond(changed);await assert.rejects(v.run(scope,sessionId,signal()));assert.equal(v.calls(),2);
 }
});
test('expiry and cancellation fail closed before or during read',async()=>{
 const c=new AbortController(),f=fixture();c.abort();await assert.rejects(f.run(scope,sessionId,c.signal));assert.equal(f.calls(),0);
 const a=fixture();a.setChunks(async function*(){yield data.subarray(0,1);a.setTime(200);yield data.subarray(1);});await assert.rejects(a.run(scope,sessionId,signal()));assert.equal(a.calls(),1);
 const b=fixture(),d=new AbortController();b.setChunks(async function*(){yield data;d.abort();});await assert.rejects(b.run(scope,sessionId,d.signal));assert.equal(b.calls(),1);
});
