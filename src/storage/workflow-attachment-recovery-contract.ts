// Inactive operator recovery contract. No ordinary transfer or client
// supplied positive evidence accepted by the coordinator.
import {storageId} from './user-storage-repository-scope.ts';
import {planWorkflowMultipart} from './workflow-attachment-multipart-contract.ts';
import {parsePartIntent} from './multipart-contract.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
const fail=():never=>{throw Error('WORKFLOW_RECOVERY_UNCONFIRMED');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const opaque=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export function parseWorkflowRecoveryCommand(op:'recoveryApprove'|'recoveryOpen'|'recoveryObserve',raw:unknown){
 if(op==='recoveryApprove'){
  const v=exact(raw,'attemptId,confirm,operationId,operatorId');
  if(!storageId(v.attemptId)||!storageId(v.operationId)||!storageId(v.operatorId)||v.confirm!==true)return fail();
  return Object.freeze({attemptId:v.attemptId,operationId:v.operationId,operatorId:v.operatorId,confirm:true});
 }
 if(op==='recoveryOpen'){
  const v=exact(raw,'assertionId,jobId');
  if(!storageId(v.assertionId)||!storageId(v.jobId))return fail();
  return Object.freeze({assertionId:v.assertionId,jobId:v.jobId});
 }
 const v=exact(raw,'assertionId,evidenceDigest,intentDigest,jobId,operationId,providerId');
 if(!storageId(v.assertionId)||!storageId(v.jobId)||!storageId(v.operationId)||!hash(v.intentDigest)||!hash(v.evidenceDigest)||!opaque(v.providerId))return fail();
 return Object.freeze({assertionId:v.assertionId,jobId:v.jobId,operationId:v.operationId,intentDigest:v.intentDigest,evidenceDigest:v.evidenceDigest,providerId:v.providerId});
}
export function parseWorkflowRecoveryWork(raw:unknown,jobId:string,manifest:readonly RuntimeDestination[]){
 const v=exact(raw,'attemptId,bytes,destinationId,expiresAt,fingerprint,jobExpiresAt,jobId,kind,mode,objectId,operation,partBytes,partCount,reservationId,sha256');
 if(v.jobId!==jobId||!storageId(v.attemptId)||!storageId(v.reservationId)||!storageId(v.objectId)||!storageId(v.destinationId)||!hash(v.fingerprint)||!hash(v.sha256)||
 typeof v.bytes!=='number'||!Number.isSafeInteger(v.bytes)||v.bytes<1||v.bytes>10485760||
 typeof v.expiresAt!=='number'||!Number.isSafeInteger(v.expiresAt)||v.expiresAt+120000>Date.now()||
 typeof v.jobExpiresAt!=='number'||!Number.isSafeInteger(v.jobExpiresAt)||v.jobExpiresAt<=Date.now()||
 !manifest.some(d=>d.destinationId===v.destinationId&&d.mode===v.mode&&d.fingerprint===v.fingerprint))return fail();
 const o=exact(v.operation,'action,intentDigest,operationId,partLength,partNumber,partSha1,partSha256,providerId,sequence');
 if(!storageId(o.operationId)||!hash(o.intentDigest))return fail();
 const empty=o.partLength===null&&o.partNumber===null&&o.partSha1===null&&o.partSha256===null;
 let part:null|ReturnType<typeof parsePartIntent>=null;
 if(v.kind==='single'){
  if(v.bytes>5000000||v.partBytes!==null||v.partCount!==null||o.action!=='put'||o.sequence!==1||!empty||o.providerId!==null)return fail();
 }else if(v.kind==='multipart'){
  const g=planWorkflowMultipart(v.bytes);
  if(v.partBytes!==g.partBytes||v.partCount!==g.partCount)return fail();
  if(o.action==='start'){if(o.sequence!==1||!empty||o.providerId!==null)return fail();}
  else if(o.action==='finish'){if(o.sequence!==4||!empty||!opaque(o.providerId))return fail();}
  else if(o.action==='part'){
   if((o.partNumber!==1&&o.partNumber!==2)||o.sequence!==o.partNumber+1||!opaque(o.providerId))return fail();
   part=parsePartIntent({partNumber:o.partNumber,offset:(o.partNumber-1)*g.partBytes,bytes:o.partLength,sha1:o.partSha1,sha256:o.partSha256},g);
  }else return fail();
 }else return fail();
 return Object.freeze({...v,kind:v.kind,partBytes:v.partBytes,partCount:v.partCount,attemptId:v.attemptId,reservationId:v.reservationId,objectId:v.objectId,destinationId:v.destinationId,bytes:v.bytes,sha256:v.sha256,
 expiresAt:v.expiresAt,jobExpiresAt:v.jobExpiresAt,operation:Object.freeze({...o,action:o.action,providerId:o.providerId,operationId:o.operationId,intentDigest:o.intentDigest}),part:part&&Object.freeze(part)});
}
