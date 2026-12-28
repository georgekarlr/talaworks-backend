import {createHash} from 'node:crypto';
import {isAbsolute} from 'node:path';
import {privateVolume} from './private-volume.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import {StorageUnavailable,type PrivateObjectStore} from './private-object-store.ts';
import {parsePartIntent,validateMultipartGeometry,type PartIntent} from './multipart-contract.ts';
import type {MultipartTarget,MultipartProviderRef} from './b2-multipart-store.ts';
import type {MultipartStore} from './multipart-orchestrator.ts';
import type {OwnerStore} from './owner-store.ts';
import type {RuntimeDestination} from './destination-manifest.ts';

const uuid=/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/;
const hash=(data:Uint8Array|string,algorithm='sha256')=>createHash(algorithm).update(data).digest('hex');
function fail():never{throw new StorageUnavailable();}
export type VolumeBinding={destinationId:string;volumeId:string;root:string};
export function parseVolumeBindings(raw:unknown):VolumeBinding[]{
 if(!Array.isArray(raw)||!raw.length||raw.length>32)return fail();
 const ids=new Set<string>(),roots=new Map<string,string>(),volumes=new Map<string,string>();
 return raw.map(row=>{
  if(!row||typeof row!=='object'||Object.keys(row).sort().join(',')!=='destinationId,root,volumeId')return fail();
  const {destinationId,root,volumeId}=row;
  if(typeof root!=='string'||!isAbsolute(root)||root==='/'||typeof destinationId!=='string'||!uuid.test(destinationId)||
     typeof volumeId!=='string'||!uuid.test(volumeId)||ids.has(destinationId)||
     roots.has(root)&&roots.get(root)!==volumeId||volumes.has(volumeId)&&volumes.get(volumeId)!==root)return fail();
  ids.add(destinationId);roots.set(root,volumeId);volumes.set(volumeId,root);
  return {destinationId,root,volumeId};
 });
}
export function volumeManifest({destinationId,volumeId}:VolumeBinding):RuntimeDestination{
 return {destinationId,mode:'talaworks_managed',fingerprint:hash(JSON.stringify(['posix-volume-v1',destinationId,volumeId]))};
}

async function read(store:PrivateObjectStore,id:string,digest:string,bytes:number,signal:AbortSignal){
 const body=Buffer.alloc(bytes);let offset=0;
 for await(const chunk of store.reader({objectId:id,generation:digest}).read(id,bytes,signal)){
  body.set(chunk,offset);offset+=chunk.length;
 }
 if(offset!==bytes||hash(body)!==digest)return fail();
 return body;
}

// Temporary session records and parts are isolated from final documents. Only
// the multipart adapter can retire its own staging data, never committed files.
export async function openAttachmentVolume({root,volumeId,destinationId}:VolumeBinding){
 const scope=await privateVolume(root,volumeId);
 const documents=scope(destinationId,'case'),session=scope(destinationId,'session');
 const parts=(['part1','part2','part3'] as const).map(space=>scope(destinationId,space));
 const store:PrivateObjectStore={
  destinationId,
  async put(r,input,signal){
   const ref=await documents.put(r,input,signal);
   return {objectId:ref.objectId,generation:ref.objectId+'.'+ref.generation};
  },
  reader(ref){
   const prefix=ref.objectId+'.';
   if(!ref.generation.startsWith(prefix))return fail();
   const tokens=ref.generation.slice(prefix.length).split('.');
   const source=tokens.length===1?documents:tokens.length===2&&uuid.test(tokens[0])?scope(destinationId,'multipart-'+tokens[0] as `multipart-${string}`):fail();
   return source.reader({objectId:ref.objectId,generation:tokens.at(-1)!});
  }
 };
 function binding(t:MultipartTarget,signal:AbortSignal,r?:MultipartProviderRef){
  signal.throwIfAborted();validateMultipartGeometry(t);
  if(t.destinationId!==destinationId||!uuid.test(t.objectId)||!uuid.test(t.sessionId)||
    !Number.isSafeInteger(t.expiresAt)||t.expiresAt<=Date.now()||!(/^[a-f0-9]{64}$/.test(t.sha256))||
    t.bytes>MAX_STAGED_BYTES||t.partCount>parts.length)return fail();
  const ref={objectId:t.objectId,providerId:t.objectId+'.'+t.sessionId+'.'+t.sha256};
  if(r&&(r.objectId!==ref.objectId||r.providerId!==ref.providerId))return fail();
  const data=Buffer.from(JSON.stringify([destinationId,t.sessionId,t.objectId,t.sha256,t.bytes,t.partBytes,t.partCount,t.expiresAt]));
  return {ref,data};
 }
 async function save(target:typeof documents,id:string,bytes:Uint8Array,digest:string,t:MultipartTarget,signal:AbortSignal){
  // Internal binary segments never set the applicant's declared format.
  return target.write({objectId:id,expectedBytes:bytes.length,expectedSha256:digest,expiresAt:t.expiresAt},bytes,signal);
 }
 async function check(t:MultipartTarget,signal:AbortSignal,r?:MultipartProviderRef){
  const {data,ref}=binding(t,signal,r);
  await read(session,t.sessionId,hash(data),data.length,signal);
  return ref;
 }
 async function part(t:MultipartTarget,r:MultipartProviderRef,input:PartIntent,signal:AbortSignal,source?:Uint8Array){
  const intent=parsePartIntent(input,t),{partNumber,bytes,sha256,sha1}=intent;
  if(source&&source.byteLength!==bytes)return fail();
  const snapshot=source?Buffer.from(source):null;
  await check(t,signal,r);
  const slot=parts[partNumber-1];
  if(snapshot){
   if(hash(snapshot)!==sha256||hash(snapshot,'sha1')!==sha1)return fail();
   await save(slot,t.sessionId,snapshot,sha256,t,signal);
  }
  const data=await read(slot,t.sessionId,sha256,bytes,signal);
  if(hash(data,'sha1')!==sha1)return fail();
  return {partNumber,bytes,sha256,sha1};
 }
 async function retire(slot:OwnerStore,id:string,generation:string,signal:AbortSignal){
  if(await slot.removeAndVerifyAbsent({destinationId,objectId:id,generation,reservationId:id,cleanupKey:id},signal)!=='verified_absent')return fail();
 }
 async function finish(t:MultipartTarget,r:MultipartProviderRef,signal:AbortSignal,intents?:readonly PartIntent[]){
  const {data}=binding(t,signal,r);
  const final=scope(destinationId,`multipart-${t.sessionId}`);
  if(intents){
   if(intents.length!==t.partCount)return fail();
   const list=intents.map((v,i)=>{const p=parsePartIntent(v,t);if(p.partNumber!==i+1)return fail();return p;});
   await check(t,signal,r);
   const assembled=Buffer.alloc(t.bytes);
   for(const p of list){
    const chunk=await read(parts[p.partNumber-1],t.sessionId,p.sha256,p.bytes,signal);
    if(hash(chunk,'sha1')!==p.sha1)return fail();
    assembled.set(chunk,p.offset);
   }
   if(hash(assembled)!==t.sha256)return fail();
   await save(final,t.objectId,assembled,t.sha256,t,signal);
  }
  // After a lost finish response, inspect the exact final object. Never upload again.
  const result=await read(final,t.objectId,t.sha256,t.bytes,signal);
  const marker=await session.recoverVersion(t.sessionId,signal);
  if(marker!==null&&marker!==hash(data))return fail();
  for(let i=0;i<t.partCount;i++){
   const slot=parts[i],generation=await slot.recoverVersion(t.sessionId,signal);
   if(generation===null)continue;
   if(marker===null||generation!==hash(result.subarray(i*t.partBytes,(i+1)*t.partBytes)))return fail();
   await retire(slot,t.sessionId,generation,signal);
  }
  if(marker)await retire(session,t.sessionId,marker,signal);
  return {objectId:t.objectId,generation:r.providerId};
 }
 const multipart:MultipartStore={
  destinationId,
  async start(t,signal){
   const {data,ref}=binding(t,signal);
   await save(session,t.sessionId,data,hash(data),t,signal);
   return ref;
  },
  reconcileStart:(t,signal)=>check(t,signal),
  uploadPart:(t,r,i,bytes,signal)=>part(t,r,i,signal,bytes),
  reconcilePart:(t,r,i,signal)=>part(t,r,i,signal),
  finish:(t,r,intents,signal)=>finish(t,r,signal,intents),
  reconcileFinished:(t,r,signal)=>finish(t,r,signal)
 };
 return {store,multipart,manifest:volumeManifest({root,volumeId,destinationId})};
}
