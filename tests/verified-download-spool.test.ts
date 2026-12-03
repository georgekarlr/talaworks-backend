import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {withVerifiedDownload} from '../src/storage/verified-download-spool.ts';
import type {DownloadTarget} from '../src/storage/attachment-download.ts';
import type {PrivateObjectStore} from '../src/storage/private-object-store.ts';
const bytes=Buffer.alloc(200000,42);
const target:DownloadTarget={submissionId:'s',attachmentId:'a',destinationId:'d',objectId:'o',generation:'v1',bytes:bytes.length,sha256:createHash('sha256').update(bytes).digest('hex'),mime:'text/plain'};
const signal=()=>new AbortController().signal;
function store(source:()=>AsyncIterable<Uint8Array>):PrivateObjectStore{
 return {destinationId:'d',async put(){throw Error('unexpected write');},reader(ref){assert.deepEqual(ref,{objectId:'o',generation:'v1'});return {read(id,limit){assert.equal(id,'o');assert.equal(limit,bytes.length);return source();}};}};
}
async function* good(){yield bytes.subarray(0,100003);yield bytes.subarray(100003);}
test('spool fully verifies bytes, reauthorizes, then delivers bounded chunks from the same generation',async()=>{
 let checks=0,completed=false;
 const s=store(async function*(){yield* good();completed=true;});
 const result=await withVerifiedDownload(async()=>{checks++;return target;},()=>s,signal(),async download=>{
  assert.equal(checks,2);assert.equal(completed,true);assert.equal(download.length,bytes.length);assert.equal(download.mime,'text/plain');
  const chunks:Uint8Array[]=[];
  for await(const part of download.chunks){assert.ok(part.byteLength<=65536);chunks.push(part);}
  return Buffer.concat(chunks);
 });
 assert.deepEqual(result,bytes);
});
test('wrong digest, short/long read, read error and revoked or changed scope never deliver a byte',async()=>{
 for(const kind of ['digest','short','long','provider','revoked','generation','destination','mime','hash']){
  let checks=0,delivered=false;
  const s=store(async function*(){
   if(kind==='provider'){yield bytes.subarray(0,3);throw Error('provider unavailable');}
   if(kind==='digest'){yield Buffer.alloc(bytes.length,1);return;}
   if(kind==='short'){yield bytes.subarray(1);return;}
   if(kind==='long'){yield bytes;yield Buffer.from([1]);return;}
   yield* good();
  });
  await assert.rejects(withVerifiedDownload(async()=>{
   checks++;
   if(checks===2){
    if(kind==='revoked')throw Error('revoked');
    if(kind==='generation')return {...target,generation:'v2'};
    if(kind==='destination')return {...target,destinationId:'other'};
    if(kind==='mime')return {...target,mime:'application/pdf'};
    if(kind==='hash')return {...target,sha256:'a'.repeat(64)};
   }
   return target;
  },()=>s,signal(),async()=>{delivered=true;}),/ATTACHMENT_READ_UNAVAILABLE/);
  assert.equal(delivered,false,kind);
 }
});
test('cancellation before verification, during provider read and after reauthorization fails closed',async()=>{
 for(const when of ['initial','reading','reauthorizing']){
  const c=new AbortController();let calls=0,delivered=false;
  if(when==='initial')c.abort();
  const s=store(async function*(){yield bytes.subarray(0,3);if(when==='reading')c.abort();yield bytes.subarray(3);});
  await assert.rejects(withVerifiedDownload(async()=>{if(++calls===2&&when==='reauthorizing')c.abort();return target;},()=>s,c.signal,async()=>{delivered=true;}),/ATTACHMENT_READ_UNAVAILABLE/);
  assert.equal(delivered,false);
 }
});
test('consumer cancellation and failure close the private descriptor; escaped iterator cannot continue',async()=>{
 for(const mode of ['cancel','throw','return']){
  const c=new AbortController();let escaped:AsyncIterator<Uint8Array>|undefined;
  const work=withVerifiedDownload(async()=>target,()=>store(good),c.signal,async download=>{
   escaped=download.chunks[Symbol.asyncIterator]();
   assert.equal((await escaped.next()).done,false);
   if(mode==='cancel'){c.abort();await escaped.next();}
   if(mode==='throw')throw Error('consumer failure');
  });
  if(mode==='return')await work;else await assert.rejects(work,/ATTACHMENT_READ_UNAVAILABLE/);
  assert.ok(escaped);
  if(mode==='cancel')assert.equal((await escaped.next()).done,true);
  else await assert.rejects(escaped.next());
 }
});
test('invalid target size and digest or missing destination fail before provider access',async()=>{
 for(const t of [{...target,bytes:0},{...target,bytes:10485761},{...target,bytes:1.5},{...target,sha256:'bad'}]){
  let resolved=false;
  await assert.rejects(withVerifiedDownload(async()=>t,()=>{resolved=true;return store(good);},signal(),async()=>{}),/ATTACHMENT_READ_UNAVAILABLE/);
  assert.equal(resolved,false);
 }
 await assert.rejects(withVerifiedDownload(async()=>target,()=>undefined,signal(),async()=>{}),/ATTACHMENT_READ_UNAVAILABLE/);
});
