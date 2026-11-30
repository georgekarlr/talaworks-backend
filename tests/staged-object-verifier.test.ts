import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {verifyStagedObject,type StagedReservation,type PrivateStagingReader,type ContentScanner} from '../src/storage/staged-object-verifier.ts';
const bytes=Buffer.from('%PDF-fixture-not-a-real-document');
const objectId='10000000-0000-4000-8000-000000000001';
const reservation:StagedReservation={objectId,expectedBytes:bytes.length,expectedSha256:createHash('sha256').update(bytes).digest('hex'),allowedMimeTypes:['application/pdf'],expiresAt:1000};
const reader=(b:Buffer):PrivateStagingReader=>({async *read(id,limit){assert.equal(id,objectId);assert.equal(limit,reservation.expectedBytes);yield b.subarray(0,3);yield b.subarray(3);}});
const clean:ContentScanner={async scan(){return 'clean';}};
test('bounded immutable object evidence requires actual bytes, digest, type and scanner',async()=>{
 assert.deepEqual(await verifyStagedObject(reservation,reader(bytes),clean,()=>0),{objectId,bytes:bytes.length,sha256:reservation.expectedSha256,mime:'application/pdf'});
});
test('expired, wrong hash, oversized, truncated, wrong MIME and rejected/unknown scans fail closed',async()=>{
 for(const [r,b,s] of [
  [{...reservation,expiresAt:0},bytes,clean],
  [{...reservation,expectedSha256:'0'.repeat(64)},bytes,clean],
  [reservation,Buffer.concat([bytes,Buffer.from('x')]),clean],
  [reservation,bytes.subarray(0,-1),clean],
  [{...reservation,allowedMimeTypes:['image/png']},bytes,clean],
  [reservation,bytes,{async scan(){return 'rejected';}}],
  [reservation,bytes,{async scan(){return 'unknown';}}],
  [reservation,bytes,{async scan(){throw new Error('scanner unavailable');}}]
 ] as [StagedReservation,Buffer,ContentScanner][])await assert.rejects(verifyStagedObject(r,reader(b),s,()=>0),/STAGED_OBJECT_NOT_VERIFIED/);
});
test('aborted request cannot produce verified evidence',async()=>{
 const c=new AbortController();c.abort();
 await assert.rejects(verifyStagedObject(reservation,reader(bytes),clean,()=>0,c.signal),/STAGED_OBJECT_NOT_VERIFIED/);
});
