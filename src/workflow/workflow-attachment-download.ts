import {parseDownloadTarget,readCommittedAttachment} from '../storage/attachment-download.ts';
import type {WorkflowReadBinding} from './workflow-attachment-transfer-contract.ts';

export type WorkflowDownloadRequest=Readonly<{
 organizationId:string;groupId:string;applicationId:string;visitId:string;stepInstanceId:string;
 submissionId:string;fieldId:string;submissionRevision:number;access:'applicant'|'staff';history:boolean;attachmentId:string;
}>;
export interface WorkflowDownloadRepository{
 // Resolve with the authenticated session in a fresh transaction each time.
 // Never hold the authorization locks across a provider read.
 target(request:WorkflowDownloadRequest):Promise<unknown>;
}
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_DOWNLOAD_UNAVAILABLE');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const ids=['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','fieldId','attachmentId'] as const;
const keys=[...ids,'submissionRevision','access','history'] as const;
const targetKeys=[...keys,'actorId','destinationId','mode','fingerprint','objectId','generation','bytes','sha256','mime'];
function exact(raw:unknown,fields:readonly string[]):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const value=raw as Record<string,unknown>;
 if(Object.keys(value).length!==fields.length||!fields.every(k=>Object.hasOwn(value,k)))return fail();
 return value;
}
function pin(input:WorkflowDownloadRequest){
 const q=Object.freeze({...input});
 exact(q,keys);
 if(!ids.every(k=>id(q[k]))||!Number.isSafeInteger(q.submissionRevision)||q.submissionRevision<1||q.submissionRevision>2147483646||
  (q.access!=='applicant'&&q.access!=='staff')||typeof q.history!=='boolean')return fail();
 return q;
}

// The caller supplies the authenticated actor independently of the request.
// A listing, a storage key or an earlier successful read conveys no authority.
export function createWorkflowAttachmentDownload(repo:WorkflowDownloadRepository,bindings:readonly WorkflowReadBinding[]){
 const stores=new Map<string,WorkflowReadBinding>();
 if(!bindings.length||bindings.length>32)return fail();
 for(const b of bindings){
  if(!id(b.destinationId)||stores.has(b.destinationId)||b.store.destinationId!==b.destinationId||
   (b.mode!=='talaworks_managed'&&b.mode!=='byos')||typeof b.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(b.fingerprint))return fail();
  stores.set(b.destinationId,{...b});
 }
 return async(actorId:string,input:WorkflowDownloadRequest,signal:AbortSignal):Promise<Buffer>=>{
  try{
   if(!id(actorId)||signal.aborted)return fail();
   const request=pin(input);
   async function authorize(){
    const v=exact(await repo.target(request),targetKeys);
    if(v.actorId!==actorId||!keys.every(k=>v[k]===request[k]))return fail();
    const file=parseDownloadTarget(v,request.submissionId,request.attachmentId);
    const binding=stores.get(file.destinationId);
    if(!binding||binding.mode!==v.mode||binding.fingerprint!==v.fingerprint||binding.store.destinationId!==file.destinationId)return fail();
    return file;
   }
   // Bounded buffering, pinned generation, exact byte count and digest, then
   // fresh authorization. Only the verified payload leaves this boundary.
   const {bytes}=await readCommittedAttachment(authorize,id=>stores.get(id)?.store,signal);
   return bytes;
  }catch{return fail();}
 };
}
