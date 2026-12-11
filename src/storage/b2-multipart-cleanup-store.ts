import {boundedJson,createB2Access,type B2Config} from './b2-private-store.ts';
import {validateMultipartGeometry,parsePartIntent,verifyProviderPart,type PartIntent} from './multipart-contract.ts';
import type {MultipartTarget} from './b2-multipart-store.ts';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
const fail=():never=>{throw Error('MULTIPART_CLEANUP_UNCONFIRMED');};
export type MultipartObservation={state:'absent';providerId:null}|{state:'unfinished'|'finished';providerId:string};
export type RemovalOutcome='verified_absent'|'unknown';
export type MultipartCleanupKind='cancel'|'delete';
function obj(x:unknown):Record<string,unknown>{if(!x||typeof x!=='object'||Array.isArray(x))return fail();return x as Record<string,unknown>;}
// Dedicated cleanup candidate. B2 cancellation needs writeFiles, so never
// reuse this credential in the normal upload runtime or expose raw requests.
function createB2MultipartEvidenceStore(config:B2Config,http:typeof fetch,inspection:boolean){
 const {destinationId,bucketId,objectName,request,authorize}=inspection
  ?createB2Access(config,http,false,false,false,true)
  :createB2Access(config,http,true,false,true);
 type Auth=Awaited<ReturnType<typeof authorize>>;
 function validate(t:MultipartTarget,id:string|null,signal:AbortSignal){
  validateMultipartGeometry(t);
  if(!uuid.test(t.sessionId)||!uuid.test(t.objectId)||t.destinationId!==destinationId||!/^[a-f0-9]{64}$/.test(t.sha256)||!Number.isSafeInteger(t.expiresAt)||t.expiresAt<1||id!==null&&!opaque.test(id)||signal.aborted)return fail();
  return Object.freeze({...t});
 }
 async function post(a:Auth,method:string,body:Record<string,unknown>,signal:AbortSignal){
  return obj(await boundedJson(await request(a.api+'/b2api/v4/'+method,{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},signal)));
 }
 function match(t:MultipartTarget,a:Auth,row:unknown,expected:string|null,action:'start'|'upload'){
  const p=obj(row),info=obj(p.fileInfo);
  if(p.accountId!==a.accountId||p.bucketId!==bucketId||p.fileName!==objectName(t.objectId)||p.action!==action||typeof p.fileId!=='string'||!opaque.test(p.fileId)||expected!==null&&p.fileId!==expected||
   p.contentLength!==(action==='start'?0:t.bytes)||p.contentType!=='application/octet-stream'||p.contentSha1!=='none'||
   Object.keys(info).sort().join(',')!=='tw_session_id,tw_sha256'||info.tw_session_id!==t.sessionId||info.tw_sha256!==t.sha256)return fail();
  return p.fileId;
 }
 async function observe(t:MultipartTarget,a:Auth,id:string|null,signal:AbortSignal):Promise<MultipartObservation>{
  const name=objectName(t.objectId);
  const u=await post(a,'b2_list_unfinished_large_files',{bucketId,namePrefix:name,maxFileCount:10},signal);
  const v=await post(a,'b2_list_file_versions',{bucketId,prefix:name,maxFileCount:10},signal);
  if(!Array.isArray(u.files)||u.files.length>1||u.nextFileId!==null||!Array.isArray(v.files)||v.files.length>1||v.nextFileId!==null||v.nextFileName!==null||signal.aborted)return fail();
  const unfinished=u.files.length?match(t,a,u.files[0],id,'start'):null;
  if(v.files.length){
   const row=obj(v.files[0]);
   if(row.action==='start'){
    const seen=match(t,a,row,id,'start');
    if(unfinished!==seen)return fail();
   }else if(row.action==='upload'){
    if(unfinished!==null)return fail();
    return {state:'finished',providerId:match(t,a,row,id,'upload')};
   }else return fail();
  }
  return unfinished?{state:'unfinished',providerId:unfinished}:{state:'absent',providerId:null};
 }
 return {destinationId,
  // Observation alone is NOT evidence of quiescence, absence or release.
  async inspect(input:MultipartTarget,id:string|null,signal:AbortSignal):Promise<MultipartObservation>{
   try{const t=validate(input,id,signal);return await observe(t,await authorize(signal),id,signal);}catch{return fail();}
  },
  // Read-only recovery of a durable pending part intent, using the same
  // exact unfinished identity checks. A missing/mismatched part is unknown.
  async recoverPart(input:MultipartTarget,id:string,intent:PartIntent,signal:AbortSignal){
   try{
    if(!opaque.test(id))return fail();
    const t=validate(input,id,signal),i=parsePartIntent(intent,t),a=await authorize(signal);
    if((await observe(t,a,id,signal)).state!=='unfinished')return fail();
    const p=await post(a,'b2_list_parts',{fileId:id,startPartNumber:i.partNumber,maxPartCount:1},signal);
    if(!Array.isArray(p.parts)||p.parts.length!==1||p.nextPartNumber!==null||signal.aborted)return fail();
    return verifyProviderPart(p.parts[0],id,i);
   }catch{return fail();}
  },
  // Only call following an acknowledged, single-use cleanup intent for a
  // frozen and quiescent session. Never infer cancellation from an HTTP error.
  async remove(input:MultipartTarget,id:string,kind:MultipartCleanupKind,signal:AbortSignal):Promise<RemovalOutcome>{
   try{
    if(inspection||!opaque.test(id)||!['cancel','delete'].includes(kind))return 'unknown';
    const t=validate(input,id,signal),a=await authorize(signal),before=await observe(t,a,id,signal);
    if(before.state==='absent')return signal.aborted?'unknown':'verified_absent';
    if(before.state!==(kind==='cancel'?'unfinished':'finished'))return 'unknown';
    const name=objectName(t.objectId);
    const result=kind==='cancel'?await post(a,'b2_cancel_large_file',{fileId:id},signal):await post(a,'b2_delete_file_version',{fileName:name,fileId:id},signal);
    if(result.fileId!==id||result.fileName!==name||kind==='cancel'&&(result.accountId!==a.accountId||result.bucketId!==bucketId))return 'unknown';
    return !signal.aborted&&(await observe(t,a,id,signal)).state==='absent'&&!signal.aborted?'verified_absent':'unknown';
   }catch{return 'unknown';}
  },
  async verifyAbsent(input:MultipartTarget,id:string,signal:AbortSignal):Promise<RemovalOutcome>{
   try{if(inspection||!opaque.test(id))return 'unknown';const t=validate(input,id,signal);return (await observe(t,await authorize(signal),id,signal)).state==='absent'&&!signal.aborted?'verified_absent':'unknown';}
   catch{return 'unknown';}
  }
 };
}

export function createB2MultipartCleanupStore(config:B2Config,http:typeof fetch=fetch){
 return createB2MultipartEvidenceStore(config,http,false);
}
export function createB2MultipartInspectionStore(config:B2Config,http:typeof fetch){
 const store=createB2MultipartEvidenceStore(config,http,true);
 return Object.freeze({destinationId:store.destinationId,inspect:store.inspect,recoverPart:store.recoverPart});
}
