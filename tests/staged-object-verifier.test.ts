import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {verifyStagedObject,type StagedReservation,type PrivateStagingReader} from '../src/storage/staged-object-verifier.ts';
const bytes=Buffer.from('Ordinary integrity fixture, not a PDF');
const objectId='10000000-0000-4000-8000-000000000001';
const reservation:StagedReservation={objectId,expectedBytes:bytes.length,expectedSha256:createHash('sha256').update(bytes).digest('hex'),expectedMime:'application/pdf',allowedMimeTypes:['application/pdf'],expiresAt:1000};
const reader=(b:Buffer):PrivateStagingReader=>({async *read(id,limit){assert.equal(id,objectId);assert.equal(limit,reservation.expectedBytes);yield b.subarray(0,3);yield b.subarray(3);}});
test('integrity evidence checks actual stored bytes and digest without claiming detected MIME or safety',async()=>{
 assert.deepEqual(await verifyStagedObject(reservation,reader(bytes),()=>0),{objectId,bytes:bytes.length,sha256:reservation.expectedSha256,mime:'application/pdf'});
});
test('expired, wrong hash, oversized, truncated and disallowed declared MIME fail closed',async()=>{
 for(const [r,b] of [
  [{...reservation,expiresAt:0},bytes],
  [{...reservation,expectedSha256:'0'.repeat(64)},bytes],
  [reservation,Buffer.concat([bytes,Buffer.from('x')])],
  [reservation,bytes.subarray(0,-1)],
  [{...reservation,allowedMimeTypes:['image/png']},bytes],
 ] as [StagedReservation,Buffer][])await assert.rejects(verifyStagedObject(r,reader(b),()=>0),/STAGED_OBJECT_NOT_VERIFIED/);
});
test('aborted request and interrupted provider read cannot produce integrity evidence',async()=>{
 const c=new AbortController();c.abort();
 await assert.rejects(verifyStagedObject(reservation,reader(bytes),()=>0,c.signal),/STAGED_OBJECT_NOT_VERIFIED/);
 await assert.rejects(verifyStagedObject(reservation,{async *read(){yield bytes;throw Error('interrupted');}},()=>0),/STAGED_OBJECT_NOT_VERIFIED/);
});
