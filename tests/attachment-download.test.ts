import {withVerifiedDownload} from '../src/storage/verified-download-spool.ts';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readCommittedAttachment,type DownloadTarget} from '../src/storage/attachment-download.ts';
import type {PrivateObjectStore} from '../src/storage/private-object-store.ts';
const bytes=Buffer.from('synthetic document'),t:DownloadTarget={submissionId:'s',attachmentId:'a',destinationId:'d',objectId:'o',generation:'v1',bytes:bytes.length,sha256:createHash('sha256').update(bytes).digest('hex'),mime:'text/plain'};
test('download verifies exact content then rechecks authorization',async()=>{
 for(const kind of ['good','bad_bytes','revoked','changed_generation']){
  let calls=0;
  const store:PrivateObjectStore={destinationId:'d',async put(){throw Error();},reader(ref){assert.equal(ref.generation,'v1');return {async *read(){yield kind==='bad_bytes'?Buffer.alloc(bytes.length):bytes;}};}};
  const work=readCommittedAttachment(async()=>{calls++;if(calls===2&&kind==='revoked')throw Error();return calls===2&&kind==='changed_generation'?{...t,generation:'v2'}:t;},()=>store,new AbortController().signal);
  if(kind==='good'){assert.deepEqual((await work).bytes,bytes);assert.equal(calls,2);}else await assert.rejects(work,/ATTACHMENT_READ_UNAVAILABLE/);
 }
});

for(const mode of ['buffer','spool']){
 const read=(target:()=>Promise<DownloadTarget>,store:PrivateObjectStore)=>
  mode==='buffer'?readCommittedAttachment(target,()=>store,new AbortController().signal):
   withVerifiedDownload(target,()=>store,new AbortController().signal,async()=>true);
 test(mode+' pins the authorized record even if its source reuses one mutable object',async()=>{
  for(const change of [{attachmentId:'another'},{submissionId:'another'},{generation:'v2'},{objectId:'other'},{destinationId:'other'},{mime:'application/pdf' as const},{bytes:1},{sha256:'0'.repeat(64)}]){
   const target={...t};
   let checks=0;
   const store:PrivateObjectStore={destinationId:'d',async put(){throw Error();},reader(){
    return {async *read(){yield bytes;Object.assign(target,change);}};
   }};
   await assert.rejects(read(async()=>{checks++;return target;},store),/ATTACHMENT_READ_UNAVAILABLE/);
   assert.ok(checks>=1);
  }
 });
 test(mode+' rejects malformed read targets before provider access',async()=>{
  let reads=0;
  const store:PrivateObjectStore={destinationId:'d',async put(){throw Error();},reader(){reads++;throw Error();}};
  for(const change of [{bytes:10485761},{bytes:1.5},{bytes:0},{generation:''},{objectId:''},{sha256:'invalid'}]){
   await assert.rejects(read(async()=>({...t,...change}),store),/ATTACHMENT_READ_UNAVAILABLE/);
  }
  assert.equal(reads,0);
 });
}
