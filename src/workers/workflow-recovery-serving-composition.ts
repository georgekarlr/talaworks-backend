// Unmounted role-specific serving candidates. Owner metadata, applicant,
// staff, inspection and cleanup are independent serving factories.
import {ApiError} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import type {ProviderCredentialEntry} from '../storage/destination-manifest.ts';
import type {WorkflowQuiescenceAuthority} from '../storage/workflow-attachment-quiescence.ts';
import {storageId} from '../storage/user-storage-repository-scope.ts';
import {createWorkflowProofSigner} from '../storage/workflow-attachment-signed-contract.ts';
import {createWorkflowPrivateTransport} from '../storage/workflow-attachment-private-transport.ts';
import {createWorkflowRecoveryInspection} from '../storage/workflow-attachment-recovery-inspection.ts';
import {createWorkflowSignedRemovalRuntime} from '../storage/workflow-attachment-signed-removal-runtime.ts';
import {isConversationOperation,isAssignmentOperation,parseConversationCommand,parseConversationResult,parseAssignmentCommand,parseAssignmentResult} from '../storage/workflow-conversation-assignment-contract.ts';
import {isStaffOperation,parseStaffCommand,parseStaffResult} from '../storage/workflow-staff-contract.ts';
import {isApplicantOperation,parseApplicantCommand,parseApplicantResult} from '../storage/workflow-applicant-contract.ts';
import {isOwnerOperation,parseOwnerCommand,parseOwnerResult} from '../storage/workflow-owner-command-contract.ts';
import {parseOwnerAdmissionCommand,parseOwnerAdmissionReceipt} from '../storage/workflow-owner-admission-contract.ts';
import {parseClosedRetirement,parseClosedRetirementReceipt,parseClosedReservationPageInput,parseClosedReservationPage,parseUnspentRetirementReceipt} from '../storage/workflow-attachment-retirement-contract.ts';
import {parseRecoveryCandidateInput,parseRecoveryCandidatePage} from '../storage/workflow-recovery-candidates-contract.ts';
import {parseRecoveryPageInput,parseRecoveryJobsPage,parseAssignedRecoveryJobsPage,parseRecoveryRenewReceipt} from '../storage/workflow-attachment-recovery-continuation.ts';
import {parseRecoveryOperatorPageInput,parseRecoveryOperatorPage} from '../storage/workflow-recovery-operator-contract.ts';
import {parseWorkflowRecoveryCommand} from '../storage/workflow-attachment-recovery-contract.ts';
import {createLedgerRequestAdmission,withinStorageDeadline,type LedgerRequestContext} from './workflow-ledger-request-admission.ts';
import {normalizeStorageRequest} from './storage-request.ts';
import {workflowRecoveryRoute,planWorkflowRecoveryRequest,WORKFLOW_RECOVERY_HEADERS,type WorkflowRecoverySurface} from './workflow-recovery-route.ts';
type ProofSecrets=Readonly<{publishableKey:string;proofKey:Uint8Array}>;
type InspectionSecrets=Readonly<ProofSecrets&{intentKey:Uint8Array;inspectionCatalog:readonly ProviderCredentialEntry<'inspection'>[]}>;
type CleanupSecrets=Readonly<ProofSecrets&{intentKey:Uint8Array;cleanupCatalog:readonly ProviderCredentialEntry<'cleanup'>[];multipartCleanupCatalog?:readonly ProviderCredentialEntry<'multipart-cleanup'>[]}>;
type Common=Readonly<{project:string;apiOrigin:string;frontendOrigin:string;candidateReviewed?:boolean;
 limit:(request:Request,signal:AbortSignal)=>Promise<boolean>;verify:(token:string,signal:AbortSignal)=>Promise<VerifiedActor>;
 // This provider supplies signing material only, not storage keys.
 proofSecrets:(context:LedgerRequestContext)=>ProofSecrets;http:typeof fetch}>;
export type WorkflowInspectionServingConfig=Common&Readonly<{
 inspectionSecrets:(context:LedgerRequestContext)=>Omit<InspectionSecrets,keyof ProofSecrets>;
}>;
export type WorkflowCleanupServingConfig=Common&Readonly<{
 cleanupSecrets:(context:LedgerRequestContext)=>Omit<CleanupSecrets,keyof ProofSecrets>;
 quiescenceAuthority:WorkflowQuiescenceAuthority;
}>;
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const bearer=/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
function confirmation(raw:unknown){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).join(',')!=='confirm'||(raw as Record<string,unknown>).confirm!==true)throw new ApiError(400,'INVALID_REQUEST');
}
function approval(raw:unknown,jobId?:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='jobId,status')return fail();
 const v=raw as Record<string,unknown>;
 if(!storageId(v.jobId)||jobId!==undefined&&v.jobId!==jobId||v.status!==(jobId===undefined?'approved-held':'removal-approved-held'))return fail();
 return {jobId:v.jobId,status:v.status};
}
type Action=(kind:NonNullable<ReturnType<typeof workflowRecoveryRoute>>['kind'],jobId:string|null,raw:unknown,context:LedgerRequestContext,sign:ReturnType<typeof createWorkflowProofSigner>,transport:ReturnType<typeof createWorkflowPrivateTransport>)=>Promise<unknown>;
function serving(config:Common,surface:WorkflowRecoverySurface,action:Action){
 const {project,apiOrigin,frontendOrigin,limit,verify,http,proofSecrets}=config;
 const reviewed=config.candidateReviewed===true;
 if(!frontendOrigin.startsWith('https://')||new URL(frontendOrigin).origin!==frontendOrigin||
 typeof limit!=='function'||typeof verify!=='function'||typeof http!=='function'||typeof proofSecrets!=='function')return fail();
 const admission=createLedgerRequestAdmission(project,apiOrigin,{recoverySurface:surface});
 let entering=0;
 return async(request:Request):Promise<Response>=>{
  const headers=new Headers({'cache-control':'private, no-store','x-content-type-options':'nosniff','content-security-policy':"default-src 'none'"});
  const error=(status:number,code:string)=>Response.json({error:code},{status,headers});
  let entered=false;
  try{
   const u=new URL(request.url),origin=request.headers.get('origin'),route=workflowRecoveryRoute(u.pathname,surface);
   if(origin===frontendOrigin){headers.set('access-control-allow-origin',frontendOrigin);headers.set('vary','Origin');}
   if(!reviewed||u.origin!==apiOrigin||u.username||u.password||u.search||u.hash||!route)return error(503,'SERVICE_UNAVAILABLE');
   if(origin!==null&&origin!==frontendOrigin)return error(403,'ACCESS_DENIED');
   if(request.method==='OPTIONS'){
    if(origin!==frontendOrigin||request.headers.get('access-control-request-method')!=='POST')return error(403,'ACCESS_DENIED');
    const wanted=(request.headers.get('access-control-request-headers')??'').split(',').map(x=>x.trim().toLowerCase()).filter(Boolean);
    if(wanted.some(x=>!WORKFLOW_RECOVERY_HEADERS.includes(x)))return error(403,'ACCESS_DENIED');
    headers.set('access-control-allow-methods','POST');headers.set('access-control-allow-headers',WORKFLOW_RECOVERY_HEADERS.join(', '));
    headers.set('vary','Origin, Access-Control-Request-Method, Access-Control-Request-Headers');
    return new Response(null,{status:204,headers});
   }
   if(request.method!=='POST')return error(405,'METHOD_NOT_ALLOWED');
   const plan=planWorkflowRecoveryRequest(request,surface),authorization=request.headers.get('authorization');
   if(!authorization||authorization.length>8200||!bearer.test(authorization))return error(401,'SIGN_IN_REQUIRED');
   if(entering>=8)return error(429,'TRY_AGAIN_LATER');entering++;entered=true;
   const initial=AbortSignal.any([request.signal,AbortSignal.timeout(10000)]);
   if(await withinStorageDeadline(initial,()=>limit(request,initial))!==true)return error(429,'RATE_LIMITED');
   const actor=await withinStorageDeadline(initial,()=>verify(authorization.slice(7),initial));
   if(!storageId(actor?.principalId)||!storageId(actor?.sessionId))return error(403,'ACCESS_DENIED');
   const result=await admission.run(request,actor,verify,async context=>{
    const normalized=await normalizeStorageRequest(request,plan.body,undefined,context.signal);
    let raw:unknown;try{raw=await normalized.json();}catch{throw new ApiError(400,'INVALID_REQUEST');}
    if(route.kind!=='recoveryApprove'&&route.kind!=='recoveryCandidates'&&route.kind!=='recoveryJobs'&&route.kind!=='recoveryAssignedJobs'&&route.kind!=='recoveryOperators'&&route.kind!=='retireClosed'&&route.kind!=='retireUnspent'&&route.kind!=='closedReservationPage'&&route.kind!=='admissionReadiness'&&route.kind!=='admissionConfigure'&&!isOwnerOperation(route.kind)&&!isApplicantOperation(route.kind)&&!isStaffOperation(route.kind)&&!isConversationOperation(route.kind)&&!isAssignmentOperation(route.kind))confirmation(raw);
    const proof=proofSecrets(context),sign=createWorkflowProofSigner(proof.proofKey);
    const transport=createWorkflowPrivateTransport({project,publishableKey:proof.publishableKey,authorization,actor:context.actor,signal:context.signal,http:context.transport('user-storage',http)});
    const value=await action(route.kind,route.jobId,raw,context,sign,transport);
    return Response.json(value);
   });
   if(result.status!==200||result.headers.get('content-type')?.split(';')[0].trim()!=='application/json'){void result.body?.cancel().catch(()=>{});return fail();}
   headers.set('content-type','application/json');
   return new Response(result.body,{status:200,headers});
  }catch(e){
   if(e instanceof ApiError&&[400,401,403,405,413,415,429].includes(e.status))return error(e.status,e.code);
   return error(503,'SERVICE_UNAVAILABLE');
  }finally{if(entered)entering--;}
 };
}
// Owner metadata requires no provider secret source. Legacy candidate URLs
// remain stable, but only this surface admits owner configuration/retirement.
export type WorkflowOwnerServingConfig=Common;
export function createWorkflowOwnerServingCandidate(c:WorkflowOwnerServingConfig){
 return serving(c,'owner',async(kind,_jobId,raw,context,sign,transport)=>{
  if(kind==='recoveryOperators'){
   let q;try{q=parseRecoveryOperatorPageInput(raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign('recoveryOperators',context.actor,{p_request:q});
   const result=parseRecoveryOperatorPage(await transport(proof,context.signal),q,context.actor.principalId);await context.verify();return result;
  }
  if(isAssignmentOperation(kind)){
   let q;try{q=parseAssignmentCommand(kind,raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign(kind,context.actor,{p_request:q});
   const result=parseAssignmentResult(kind,await transport(proof,context.signal),q);await context.verify();return result;
  }
  if(isOwnerOperation(kind)){
   let q;try{q=parseOwnerCommand(kind,raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign(kind,context.actor,{p_request:q});
   const v=parseOwnerResult(kind,await transport(proof,context.signal),q);await context.verify();return v;
  }
  if(kind==='admissionReadiness'||kind==='admissionConfigure'){
   const configure=kind==='admissionConfigure';let q;try{q=parseOwnerAdmissionCommand(raw,configure);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign(kind,context.actor,{p_request:q});
   const v=parseOwnerAdmissionReceipt(await transport(proof,context.signal),q,configure);await context.verify();return v;
  }
  if(kind==='closedReservationPage'){
   let q;try{q=parseClosedReservationPageInput(raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign('closedReservationPage',context.actor,{p_request:q});
   const v=parseClosedReservationPage(await transport(proof,context.signal),q);await context.verify();return v;
  }
  if(kind==='retireUnspent'){
   let q;try{q=parseClosedRetirement(raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign('retireUnspent',context.actor,{p_request:q});
   const v=parseUnspentRetirementReceipt(await transport(proof,context.signal),q);await context.verify();return v;
  }
  if(kind==='retireClosed'){
   let q;try{q=parseClosedRetirement(raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign('retireClosed',context.actor,{p_request:q});
   const v=parseClosedRetirementReceipt(await transport(proof,context.signal),q);await context.verify();return v;
  }
  return fail();
 });
}
export function createWorkflowInspectionServingCandidate(c:WorkflowInspectionServingConfig){
 if(typeof c.inspectionSecrets!=='function')return fail();
 return serving(c,'inspection',async(kind,jobId,raw,context,sign,transport)=>{
  if(kind==='recoveryCandidates'){
   let q;try{q=parseRecoveryCandidateInput(raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign('recoveryCandidates',context.actor,{p_request:q});
   const v=parseRecoveryCandidatePage(await transport(proof,context.signal),q,context.actor.principalId);await context.verify();return v;
  }
  if(kind==='recoveryAssignedJobs'){
   let q;try{q=parseRecoveryPageInput(raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign('recoveryAssignedJobs',context.actor,{p_request:q});
   const result=parseAssignedRecoveryJobsPage(await transport(proof,context.signal),q);await context.verify();return result;
  }
  if(kind==='recoveryJobs'){
   let q;try{q=parseRecoveryPageInput(raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign('recoveryJobs',context.actor,{p_request:q});
   const v=parseRecoveryJobsPage(await transport(proof,context.signal),q);await context.verify();return v;
  }
  if(kind==='recoveryRenew'){
   if(!storageId(jobId))return fail();
   const proof=await sign('recoveryRenew',context.actor,{p_request:{jobId,confirm:true}});
   const v=parseRecoveryRenewReceipt(await transport(proof,context.signal),jobId,'inspection');await context.verify();return v;
  }
  if(kind==='recoveryApprove'){
   let q;try{q=parseWorkflowRecoveryCommand('recoveryApprove',raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign('recoveryApprove',context.actor,{p_request:q});
   return approval(await transport(proof,context.signal));
  }
  if(kind==='recoveryRecheckApprove'){
   if(!storageId(jobId))return fail();
   const proof=await sign('recoveryRecheckApprove',context.actor,{p_request:{jobId,confirm:true}});
   const v=await transport(proof,context.signal);await context.verify();
   if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!=='jobId,status'||(v as Record<string,unknown>).jobId!==jobId||(v as Record<string,unknown>).status!=='recheck-approved-held')return fail();
   return {jobId,status:'recheck-approved-held'};
  }
  if((kind!=='recoveryInspect'&&kind!=='recoveryRecheck')||!storageId(jobId))return fail();
  const s=c.inspectionSecrets(context);
  const runtime=createWorkflowRecoveryInspection({actor:context.actor,verify:context.verify,signal:context.signal,sign,transport,
   inspectionCatalog:s.inspectionCatalog,intentKey:s.intentKey,providerHttp:context.transport('provider',c.http)});
  const v=await runtime.inspect(jobId,kind==='recoveryRecheck');
  if(v.status!=='observed-held')return fail();
  return {status:v.status};
 });
}
export function createWorkflowCleanupServingCandidate(c:WorkflowCleanupServingConfig){
 if(typeof c.cleanupSecrets!=='function'||!c.quiescenceAuthority||typeof c.quiescenceAuthority.requestAttestation!=='function')return fail();
 return serving(c,'cleanup',async(kind,jobId,_raw,context,sign,transport)=>{
  if(!storageId(jobId))return fail();
  if(kind==='removalRenew'){
   const proof=await sign('removalRenew',context.actor,{p_request:{jobId,confirm:true}});
   const v=parseRecoveryRenewReceipt(await transport(proof,context.signal),jobId,'removal');await context.verify();return v;
  }
  if(kind==='removalApprove'){
   const proof=await sign('removalApprove',context.actor,{p_request:{jobId,confirm:true}});
   return approval(await transport(proof,context.signal),jobId);
  }
  if(kind==='removalSettle'){
   const proof=await sign('removalSettle',context.actor,{p_request:{jobId,confirm:true}});
   const v=await transport(proof,context.signal);await context.verify();
   if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!=='jobId,status'||(v as Record<string,unknown>).jobId!==jobId||(v as Record<string,unknown>).status!=='removed')return fail();
   return {jobId,status:'removed'};
  }
  if(kind!=='removalExecute')return fail();
  const s=c.cleanupSecrets(context);
  const runtime=createWorkflowSignedRemovalRuntime({actor:context.actor,verify:context.verify,signal:context.signal,sign,transport,
   cleanupCatalog:s.cleanupCatalog,multipartCleanupCatalog:s.multipartCleanupCatalog,intentKey:s.intentKey,providerHttp:context.transport('provider',c.http),
   quiescenceAuthority:{...c.quiescenceAuthority,requestAttestation:(challenge,signal)=>withinStorageDeadline(signal,()=>c.quiescenceAuthority.requestAttestation(challenge,signal))}});
  const v=await runtime.remove(jobId);
  if(v.status!=='removed')return fail();
  return {status:v.status};
 });
}

// Distinct unmounted applicant-only factory. No provider secret loaders.
export type WorkflowApplicantServingConfig=Common;
export function createWorkflowApplicantServingCandidate(c:WorkflowApplicantServingConfig){
 return serving(c,'applicant',async(kind,_jobId,raw,context,sign,transport)=>{
  if(isConversationOperation(kind)&&kind.startsWith('applicant')){
   let q;try{q=parseConversationCommand(kind,raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign(kind,context.actor,{p_request:q});
   const result=parseConversationResult(kind,await transport(proof,context.signal),q);await context.verify();return result;
  }
  if(!isApplicantOperation(kind))return fail();
  let q;try{q=parseApplicantCommand(kind,raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
  const proof=await sign(kind,context.actor,{p_request:q});
  const result=parseApplicantResult(kind,await transport(proof,context.signal),q);
  await context.verify();return result;
 });
}

// Distinct unmounted staff-only factory. No provider credentials.
export type WorkflowStaffServingConfig=Common;
export function createWorkflowStaffServingCandidate(c:WorkflowStaffServingConfig){
 return serving(c,'staff',async(kind,_jobId,raw,context,sign,transport)=>{
  if(isConversationOperation(kind)&&kind.startsWith('staff')){
   let q;try{q=parseConversationCommand(kind,raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
   const proof=await sign(kind,context.actor,{p_request:q});
   const result=parseConversationResult(kind,await transport(proof,context.signal),q);await context.verify();return result;
  }
  if(!isStaffOperation(kind))return fail();
  let q;try{q=parseStaffCommand(kind,raw);}catch{throw new ApiError(400,'INVALID_REQUEST');}
  const proof=await sign(kind,context.actor,{p_request:q});
  const result=parseStaffResult(kind,await transport(proof,context.signal),q);
  await context.verify();return result;
 });
}
