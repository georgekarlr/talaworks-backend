// Unregistered, transport-independent domain adapters. Canonical transfer
// claim/observation/publication belong to the separate transfer runtime.
import type {CanonicalDomainClient} from './user-storage-rpc.ts';
import {storageId as id,type StorageRepositoryScope} from './user-storage-repository-scope.ts';
import {reservationProjection,type ReserveInput} from './transfer-repository.ts';
import {parseOutputReservation} from './output-transfer-repository.ts';
import {parseDownloadTarget} from './attachment-download.ts';
import {fileLifecycleProjection,type FileLifecycleCall} from './file-lifecycle-repository.ts';
import {parseReleasedOutputPage} from './released-output-repository.ts';
import {staffPageRequest,staffPageProjection,staffCommandInput,staffCommandReceipt,type StaffPageRequest} from '../http/staff-output-page.ts';
import type {OutputCommand} from './output-management-repository.ts';
import {ATTACHMENT_PAGE_MAX} from '../http/attachment-page.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import {isAttachmentMime} from './attachment-formats.ts';
const fail=():never=>{throw Error('USER_STORAGE_REPOSITORY_UNAVAILABLE');};
const integer=(v:unknown,min=1,max=2147483646):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=min&&v<=max;
function reservationArgs(b:ReserveInput){
 if(!b||Object.keys(b).sort().join(',')!=='bytes,expectedRevision,idempotencyKey,mime,sha256,slotId'||
  !integer(b.expectedRevision)||!id(b.slotId)||!id(b.idempotencyKey)||!integer(b.bytes,1,MAX_STAGED_BYTES)||
  !isAttachmentMime(b.mime)||typeof b.sha256!=='string'||!/^[a-f0-9]{64}$/.test(b.sha256))return fail();
 return {p_revision:b.expectedRevision,p_slot:b.slotId,p_key:b.idempotencyKey,p_bytes:b.bytes,p_mime:b.mime,p_sha256:b.sha256};
}
function checkedTarget(raw:unknown,submission:string,attachment:string,scope:StorageRepositoryScope){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||
  Object.keys(raw).sort().join(',')!=='attachmentId,bytes,destinationId,generation,mime,objectId,sha256,submissionId')return fail();
 const result=parseDownloadTarget(raw,submission,attachment);
 if(!scope.hasDestination(result.destinationId))return fail();
 return result;
}
export function createUserStorageDomainRepositories(client:CanonicalDomainClient,scope:StorageRepositoryScope){
 return Object.freeze({
  reserve:(submissionId:string,input:ReserveInput)=>scope.run(async()=>{
   if(!id(submissionId))return fail();
   const args=reservationArgs(input),raw=await client.transfer('reserve',{...await scope.argumentsFor(),p_submission:submissionId,...args});
   const result=reservationProjection(raw,submissionId);
   if(result.slotId!==args.p_slot||result.bytes!==args.p_bytes||result.mime!==args.p_mime)return fail();
   return result;
  }),
  reserveOutput:(submissionId:string,draftId:string,input:ReserveInput)=>scope.run(async()=>{
   if(!id(submissionId)||!id(draftId))return fail();
   const copy={...input},args=reservationArgs(copy);
   const raw=await client.outputTransfer('reserve',{...await scope.argumentsFor(),p_submission:submissionId,p_draft:draftId,...args});
   return parseOutputReservation(raw,submissionId,draftId,copy);
  }),
  // These targets are internal. Never serialize generation/object identity to UI.
  downloadTarget:(submissionId:string,attachmentId:string)=>scope.run(async()=>{
   if(!id(submissionId)||!id(attachmentId))return fail();
   return checkedTarget(await client.transfer('downloadTarget',{...await scope.argumentsFor(),p_submission:submissionId,p_attachment:attachmentId}),submissionId,attachmentId,scope);
  }),
  releasedOutputTarget:(submissionId:string,attachmentId:string)=>scope.run(async()=>{
   if(!id(submissionId)||!id(attachmentId))return fail();
   return checkedTarget(await client.releasedOutput('target',{...await scope.argumentsFor(),p_submission:submissionId,p_attachment:attachmentId}),submissionId,attachmentId,scope);
  }),
  releasedOutputPage:(submissionId:string,after:string|null,limit:number)=>scope.run(async()=>{
   if(!id(submissionId)||!(after===null||id(after))||!integer(limit,1,ATTACHMENT_PAGE_MAX))return fail();
   const raw=await client.releasedOutput('page',{...await scope.argumentsFor(),p_submission:submissionId,p_after:after,p_limit:limit});
   return parseReleasedOutputPage(raw,{submissionId,after,limit});
  }),
  fileLifecycle:(call:FileLifecycleCall)=>scope.run(async()=>{
   if(!call||typeof call!=='object')return fail();
   const captured=structuredClone(call);
   let args:Record<string,unknown>;
   if(captured.kind==='command'){
    if(!id(captured.submissionId)||!integer(captured.revision)||!['save','submit'].includes(captured.command)||
      (captured.command==='submit'?captured.values!==null:!captured.values||typeof captured.values!=='object'||Array.isArray(captured.values)))return fail();
    args={p_submission:captured.submissionId,p_revision:captured.revision,p_command:captured.command,p_values:captured.values};
   }else{
    if(!id(captured.orgId)||!id(captured.groupId))return fail();
    args={p_org:captured.orgId,p_group:captured.groupId};
    switch(captured.kind){
     case 'control':case 'form':break;
     case 'open':if(!integer(captured.revision))return fail();args.p_revision=captured.revision;break;
     case 'create':if(!integer(captured.version)||!id(captured.key))return fail();args.p_version=captured.version;args.p_key=captured.key;break;
     default:return fail();
    }
   }
   return fileLifecycleProjection(await client.lifecycle(captured.kind,{...await scope.argumentsFor(),...args}),captured);
  }),
  staffOutputPage:(r:StaffPageRequest)=>scope.run(async()=>{
   if(!r||!id(r.submissionId)||!integer(r.caseRevision)||!integer(r.limit,1,ATTACHMENT_PAGE_MAX)||
    !(r.revision===null||integer(r.revision))||!(r.after===null||id(r.after))||r.discover!==(r.revision===null))return fail();
   const params=new URLSearchParams({caseRevision:String(r.caseRevision),limit:String(r.limit)});
   if(r.revision!==null)params.set('revision',String(r.revision));
   if(r.after!==null)params.set('after',r.after);
   const request=staffPageRequest(r.submissionId,params);
   const raw=await client.staffOutput('page',{...await scope.argumentsFor(),p_submission:request.submissionId,p_case_revision:request.caseRevision,p_revision:request.revision,p_discover:request.discover,p_after:request.after,p_limit:request.limit});
   return staffPageProjection(raw,request);
  }),
  staffOutputCommand:(submissionId:string,caseRevision:number,command:OutputCommand)=>scope.run(async()=>{
   if(!id(submissionId))return fail();
   const input=staffCommandInput({caseRevision,command:structuredClone(command)});
   const raw=await client.staffOutput('command',{...await scope.argumentsFor(),p_submission:submissionId,p_case_revision:input.caseRevision,p_command:input.command});
   return staffCommandReceipt(raw,submissionId,input);
  })
 });
}
