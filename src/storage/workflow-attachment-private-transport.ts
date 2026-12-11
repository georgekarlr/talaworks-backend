// Unmounted fixed D3 transport. No login, service-role token, arbitrary RPC
// name, credential discovery, retries, or change to the D2 outbound allowlist.
import {isStaffLargeDetail,STAFF_DETAIL_BYTES} from './workflow-staff-contract.ts';
import {isApplicantLargeDetail,APPLICANT_DETAIL_BYTES} from './workflow-applicant-contract.ts';
import {workflowEnvelopeLimit,OWNER_DETAIL_BYTES} from './workflow-owner-limits.ts';
import {storageJsonRequest,workflowOwnerDetailJsonRequest} from './storage-json-response.ts';
import {WORKFLOW_SIGNED_FIELDS,type WorkflowSignedCall} from './workflow-attachment-signed-contract.ts';
import {storageId} from './user-storage-repository-scope.ts';
import type {VerifiedActor} from './transfer-repository.ts';
const fail=():never=>{throw Error('WORKFLOW_TRANSPORT_UNAVAILABLE');};
export const WORKFLOW_PRIVATE_RPC='tw_user_workflow_storage_v1';
export function createWorkflowPrivateTransport(config:Readonly<{
 project:string;publishableKey:string;authorization:string;actor:VerifiedActor;signal:AbortSignal;
 http:typeof fetch;
}>){
 const {project,publishableKey,authorization,signal,http}=config;
 const actor=Object.freeze({...config.actor});
 if(!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(project)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey)||
 !/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(authorization)||authorization.length>8200||
 !storageId(actor.principalId)||!storageId(actor.sessionId)||signal.aborted||typeof http!=='function')return fail();
 let busy=false,failed=false,count=0;
 return async(call:WorkflowSignedCall,requestSignal:AbortSignal)=>{
  if(busy||failed||count>=12||signal.aborted||requestSignal.aborted)return fail();
  busy=true;count++;
  try{
   if(!call||Object.keys(call).sort().join(',')!=='operation,p_envelope,p_signature'||typeof call.operation!=='string'||
    !call.operation.startsWith('workflow.')||!Object.hasOwn(WORKFLOW_SIGNED_FIELDS,call.operation.slice(9))||
    typeof call.p_envelope!=='string'||new TextEncoder().encode(call.p_envelope).byteLength>workflowEnvelopeLimit(call.operation)||
    typeof call.p_signature!=='string'||!/^[a-f0-9]{64}$/.test(call.p_signature))return fail();
   const envelope=JSON.parse(call.p_envelope);
   if(!envelope||envelope.operation!==call.operation||envelope.actorId!==actor.principalId||envelope.sessionId!==actor.sessionId)return fail();
   const deadline=AbortSignal.any([signal,requestSignal,AbortSignal.timeout(10000)]);
   const detail=call.operation==='workflow.ownerVersionDetail'||isApplicantLargeDetail(call.operation)||isStaffLargeDetail(call.operation);
   const read=detail?workflowOwnerDetailJsonRequest:storageJsonRequest;
   return await read(http,project+'/rest/v1/rpc/'+WORKFLOW_PRIVATE_RPC,{
    method:'POST',headers:{apikey:publishableKey,authorization,'content-type':'application/json'},
    body:JSON.stringify({p_operation:call.operation,p_envelope:call.p_envelope,p_signature:call.p_signature})
   },detail?(isApplicantLargeDetail(call.operation)?APPLICANT_DETAIL_BYTES:isStaffLargeDetail(call.operation)?STAFF_DETAIL_BYTES:OWNER_DETAIL_BYTES):65536,deadline);
  }catch{failed=true;return fail();}finally{busy=false;}
 };
}
