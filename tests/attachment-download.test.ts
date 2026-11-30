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
