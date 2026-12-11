// Source-only authoritative workflow destination discovery. The server
// catalog contains descriptors only, never provider credentials.
import type {RuntimeDestination} from './destination-manifest.ts';
import {storageId} from './user-storage-repository-scope.ts';
import {parseWorkflowTransferRequest} from './workflow-attachment-contract.ts';
import {createWorkflowAttachmentRequestRuntime} from './workflow-attachment-request-runtime.ts';
const fail=():never=>{throw Error('WORKFLOW_DESTINATION_UNAVAILABLE');};
function descriptor(raw:unknown):Readonly<RuntimeDestination>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='destinationId,fingerprint,mode')return fail();
 const v=raw as Record<string,unknown>;
 if(!storageId(v.destinationId)||(v.mode!=='byos'&&v.mode!=='talaworks_managed')||typeof v.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(v.fingerprint))return fail();
 return Object.freeze({destinationId:v.destinationId,mode:v.mode,fingerprint:v.fingerprint});
}
type RuntimeConfig=Parameters<typeof createWorkflowAttachmentRequestRuntime>[0];
type Config=Omit<RuntimeConfig,'manifest'|'destinationId'>&Readonly<{catalog:readonly RuntimeDestination[]}>;
export async function resolveWorkflowAttachmentDestination(config:Omit<Config,'resolveReader'>){
 const {verify,signal,sign,transport}=config;
 const actor=Object.freeze({principalId:config.actor.principalId,sessionId:config.actor.sessionId});
 const request=parseWorkflowTransferRequest(config.request);
 if(!storageId(actor.principalId)||!storageId(actor.sessionId)||!Array.isArray(config.catalog)||config.catalog.length<1||config.catalog.length>1024||signal.aborted)return fail();
 const catalog=new Map<string,Readonly<RuntimeDestination>>();
 for(const raw of config.catalog){
  const d=descriptor(raw);
  if(catalog.has(d.destinationId))return fail();
  catalog.set(d.destinationId,d);
 }
 async function recheck(){
  if(signal.aborted)return fail();
  const a=await verify();
  if(signal.aborted||a.principalId!==actor.principalId||a.sessionId!==actor.sessionId)return fail();
 }
 await recheck();
 const proof=await sign('resolveDestination',actor,{p_request:request});
 if(signal.aborted||proof.operation!=='workflow.resolveDestination')return fail();
 const selected=descriptor(await transport(proof,signal));
 await recheck();
 const known=catalog.get(selected.destinationId);
 if(!known||known.mode!==selected.mode||known.fingerprint!==selected.fingerprint)return fail();
 // No caller-supplied destination selection and no fallback to another
 // catalog entry. Subsequent SQL transactions independently recheck binding.
 return Object.freeze({actor,request,destination:known});
}
export async function createSelectedWorkflowAttachmentRuntime(config:Config){
 const {actor,request,destination}=await resolveWorkflowAttachmentDestination(config);
 const {verify,signal,sign,transport,resolveReader}=config;
 return createWorkflowAttachmentRequestRuntime({actor,verify,signal,sign,transport,resolveReader,request,manifest:[destination],destinationId:destination.destinationId});
}
