// Inactive read-only publication preparation. No upload, dispatch, provider
// construction, database mutation, retry or API route. Evidence is internal.
import {verifyStagedObject} from './staged-object-verifier.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import {createStorageRepositoryScope} from './user-storage-repository-scope.ts';
import {parseWorkflowTransferRequest,parseWorkflowStoredTarget,sameWorkflowStoredTarget,parseWorkflowPublicationReceipt,type WorkflowTransferRequest,type WorkflowStoredTarget} from './workflow-attachment-contract.ts';
const fail=():never=>{throw Error('WORKFLOW_PUBLICATION_UNCONFIRMED');};
type Reader=Pick<PrivateObjectStore,'destinationId'|'reader'>;
export type WorkflowPublicationEvidence=Readonly<{
 target:WorkflowStoredTarget;objectId:string;bytes:number;sha256:string;mime:WorkflowStoredTarget['mime'];
}>;
// Future private transaction port: recheck scope, actor/session, field
// visibility, ownership, attempt observation and exact generation; commit
// receipt and both revision increments together. Not implemented here.
export type WorkflowPublicationPort=(evidence:WorkflowPublicationEvidence,signal:AbortSignal)=>Promise<unknown>;
export type WorkflowPublicationReceipt=ReturnType<typeof parseWorkflowPublicationReceipt>;
export function createWorkflowPublicationPreparation(input:Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;
 manifest:readonly RuntimeDestination[];signal:AbortSignal;
 storedTarget:(request:WorkflowTransferRequest,signal:AbortSignal)=>Promise<unknown>;
 resolveReader:(destinationId:string)=>Reader|undefined;
}>){
 const signal=input.signal,actor=Object.freeze({...input.actor});
 const manifest=Object.freeze(input.manifest.map(m=>Object.freeze({...m})));
 const scope=createStorageRepositoryScope(input.verify,manifest,actor,signal);
 if(typeof input.storedTarget!=='function'||typeof input.resolveReader!=='function')return fail();
 let used=false;
 return (raw:unknown)=>scope.run(async():Promise<WorkflowPublicationEvidence>=>{
  if(used||signal.aborted)return fail();
  used=true;
  const request=parseWorkflowTransferRequest(raw);
  async function current(){
   await scope.argumentsFor();
   const target=parseWorkflowStoredTarget(await input.storedTarget(request,signal),request,actor,manifest);
   if(signal.aborted||target.expiresAt<=Date.now())return fail();
   return target;
  }
  const first=await current(),reader=input.resolveReader(first.destinationId);
  if(!reader||reader.destinationId!==first.destinationId)return fail();
  const evidence=await verifyStagedObject({
   objectId:first.objectId,expectedBytes:first.bytes,expectedSha256:first.sha256,
   expectedMime:first.mime,allowedMimeTypes:[first.mime],expiresAt:first.expiresAt
  },reader.reader({objectId:first.objectId,generation:first.generation}),Date.now,signal);
  const second=await current();
  if(!sameWorkflowStoredTarget(first,second)||signal.aborted||first.expiresAt<=Date.now()||
   evidence.objectId!==first.objectId||evidence.bytes!==first.bytes||evidence.sha256!==first.sha256||evidence.mime!==first.mime)return fail();
  return Object.freeze({target:first,objectId:first.objectId,bytes:first.bytes,sha256:first.sha256,mime:first.mime});
 });
}
