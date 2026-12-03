import test from 'node:test';
import assert from 'node:assert/strict';
import {planMultipart,partGeometry,parsePartIntent,parseMultipartProgress,verifyProviderPart,B2_MULTIPART_MAX_BYTES,B2_MULTIPART_MAX_PARTS,B2_MULTIPART_MAX_PART_BYTES} from '../src/storage/multipart-contract.ts';
const sessionId='10000000-0000-4000-8000-000000000001';
test('multipart geometry covers minimum, boundary, current transport limit and provider maximum exactly',()=>{
 for(const bytes of [5000001,8388608,8388609,10485760,16777216,16777217,8388608*10000,8388608*10000+1,B2_MULTIPART_MAX_BYTES]){
  const g=planMultipart(bytes);
  assert.ok(g.partCount>=2&&g.partCount<=B2_MULTIPART_MAX_PARTS);
  let offset=0;
  for(let n=1;n<=g.partCount;n++){
   const p=partGeometry(g,n);
   assert.equal(p.offset,offset);assert.ok(p.bytes>0&&p.bytes<=B2_MULTIPART_MAX_PART_BYTES);
   if(n<g.partCount)assert.ok(p.bytes>=5000000);
   offset+=p.bytes;
  }
  assert.equal(offset,bytes);
 }
 for(const bytes of [0,5000000,5000000.5,B2_MULTIPART_MAX_BYTES+1,Infinity,NaN])assert.throws(()=>planMultipart(bytes));
 assert.throws(()=>planMultipart(10485760,4999999));
 assert.throws(()=>partGeometry({...planMultipart(10485760),partCount:3},1));
 assert.throws(()=>partGeometry(planMultipart(10485760),0));
});
test('intent binds exact part geometry and both digests; private fields rejected',()=>{
 const g=planMultipart(10485760),p={...partGeometry(g,2),sha1:'a'.repeat(40),sha256:'b'.repeat(64)};
 assert.deepEqual(parsePartIntent(p,g),p);
 for(const bad of [{...p,offset:p.offset-1},{...p,bytes:p.bytes+1},{...p,partNumber:1},{...p,sha1:'a'.repeat(39)},{...p,sha256:'B'.repeat(64)},{...p,filename:'private.pdf'}])assert.throws(()=>parsePartIntent(bad,g));
});
test('progress requires exact confirmed bytes, sequential pending part and coherent state',()=>{
 const g=planMultipart(10485760),p={...g,sessionId,state:'uploading',confirmedParts:1,confirmedBytes:g.partBytes,pendingPart:2};
 assert.deepEqual(parseMultipartProgress(p),p);
 for(const bad of [{...p,confirmedBytes:0},{...p,pendingPart:1},{...p,state:'start_pending'},{...p,state:'finalize_pending'},{...p,providerId:'private'},{...p,confirmedParts:3}])assert.throws(()=>parseMultipartProgress(bad));
 assert.deepEqual(parseMultipartProgress({...p,state:'finalize_pending',confirmedParts:2,confirmedBytes:g.bytes,pendingPart:null}),{...p,state:'finalize_pending',confirmedParts:2,confirmedBytes:g.bytes,pendingPart:null});
});
test('provider part evidence is bound to exact provider session, part, size and SHA-1',()=>{
 const g=planMultipart(10485760),p={...partGeometry(g,1),sha1:'a'.repeat(40),sha256:'b'.repeat(64)};
 const response={fileId:'fixture-b2-id',partNumber:1,contentLength:p.bytes,contentSha1:p.sha1};
 assert.deepEqual(verifyProviderPart(response,'fixture-b2-id',p),{partNumber:1,bytes:p.bytes,sha1:p.sha1,sha256:p.sha256});
 for(const bad of [{...response,fileId:'other'},{...response,partNumber:2},{...response,contentLength:p.bytes-1},{...response,contentSha1:'c'.repeat(40)}])assert.throws(()=>verifyProviderPart(bad,'fixture-b2-id',p));
});
