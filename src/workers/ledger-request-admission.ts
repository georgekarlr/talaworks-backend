// Unregistered request-local execution scope. PostgreSQL's canonical
// attempt/spend ledger, NOT these counters, is the distributed authority.
// No singleton DO, machine login, generic fetch, automatic replay or release
// of durable capacity based on an HTTP result or timeout.
import {ApiError} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import {storageId} from '../storage/user-storage-repository-scope.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {storageRoute,hostedStorageAdmission} from './storage-routes.ts';
import {workflowAttachmentRoute,workflowOutboundResponseLimit} from './workflow-storage-route.ts';
import {workflowRecoveryRoute,workflowRecoveryOutboundLimit,type WorkflowRecoverySurface} from './workflow-recovery-route.ts';
import {isConversationOperation,isAssignmentOperation,CONVERSATION_PAGE_BYTES,ASSIGNMENT_RESULT_BYTES} from '../storage/workflow-conversation-assignment-contract.ts';
import {isStaffOperation,isStaffLargeDetail,STAFF_DETAIL_BYTES,STAFF_PAGE_BYTES} from '../storage/workflow-staff-contract.ts';
import {isApplicantOperation,isApplicantLargeDetail,APPLICANT_DETAIL_BYTES,APPLICANT_PAGE_BYTES} from '../storage/workflow-applicant-contract.ts';
import {OWNER_DETAIL_BYTES} from '../storage/workflow-owner-limits.ts';
import {collectStorageResponse,MAX_STORAGE_JSON_RESPONSE} from './storage-response.ts';
import {storageOutboundResponseLimit,type StorageOutboundLane} from './user-storage-outbound-policy.ts';
// Application work bounds inherited from the historical source. They are
// not measured hosted capacity or provider plan limits.
export const STORAGE_REQUEST_BOUNDS=Object.freeze({inFlight:8,heavy:2,outbound:64,deadlineMs:120000});
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const busy=():never=>{throw new ApiError(429,'TRY_AGAIN_LATER');};
const bearer=/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const same=(a:VerifiedActor,b:VerifiedActor)=>a?.principalId===b.principalId&&a?.sessionId===b.sessionId;
const cancel=(r:Response|undefined)=>{if(r?.body&&!r.body.locked)void r.body.cancel().catch(()=>{});};
export async function withinStorageDeadline<T>(signal:AbortSignal,work:()=>Promise<T>,late?:(value:T)=>void):Promise<T>{
 if(signal.aborted)return fail();
 let abort=()=>{};
 const stop=new Promise<never>((_,reject)=>{abort=()=>reject(new ApiError(503,'SERVICE_UNAVAILABLE'));});
 signal.addEventListener('abort',abort,{once:true});
 try{
  if(signal.aborted)return fail();
  const pending=Promise.resolve().then(()=>{
   if(signal.aborted)return fail();return work();
  }).then(value=>{if(signal.aborted){late?.(value);return fail();}return value;});
  return await Promise.race([pending,stop]);
 }finally{signal.removeEventListener('abort',abort);}
}
async function buffered(response:Response,max:number,signal:AbortSignal){
 if(response.status<200||(response.status>=300&&response.status<400)||response.headers.has('content-encoding')||
   response.bodyUsed||response.body?.locked)return fail();
 const raw=response.headers.get('content-length');
 if(raw!==null&&(!/^(0|[1-9][0-9]{0,8})$/.test(raw)||Number(raw)>max))return fail();
 const bytes=await collectStorageResponse(response,max,raw===null?null:Number(raw),signal);
 if(signal.aborted)return fail();
 const headers=new Headers(response.headers);
 headers.set('content-length',String(bytes.byteLength));
 return new Response(response.status===204||response.status===205||response.status===304?null:bytes,{status:response.status,headers});
}
export type LedgerRequestContext=Readonly<{
 actor:Readonly<VerifiedActor>;signal:AbortSignal;
 transport:(lane:StorageOutboundLane,http:typeof fetch)=>typeof fetch;
 verify:()=>Promise<VerifiedActor>;
}>;
export function createLedgerRequestAdmission(project:string,apiOrigin:string,options?:Readonly<{workflowCandidate?:boolean;recoverySurface?:WorkflowRecoverySurface}>){
 const workflowCandidate=options?.workflowCandidate===true,recoverySurface=options?.recoverySurface;
 if(recoverySurface!==undefined&&(workflowCandidate||!['inspection','cleanup','applicant','staff','owner'].includes(recoverySurface)))return fail();
 if(!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(project)||!apiOrigin.startsWith('https://')||new URL(apiOrigin).origin!==apiOrigin)return fail();
 let inFlight=0,heavy=0;
 const actors=new Set<string>();
 return Object.freeze({
  async run(request:Request,pinned:VerifiedActor,verify:(token:string,signal:AbortSignal)=>Promise<VerifiedActor>,work:(context:LedgerRequestContext)=>Promise<Response>){
   const u=new URL(request.url),route=Object.freeze({path:u.pathname,method:request.method});
   const candidate=workflowCandidate?workflowAttachmentRoute(route.path):undefined;
   const workflow=candidate?.method===route.method?candidate:undefined;
   const recovery=recoverySurface?workflowRecoveryRoute(route.path,recoverySurface):undefined;
   if(recoverySurface&&(!recovery||recovery.method!==route.method))return fail();
   const definition=recovery?{query:'none',admission:'write'} as const:workflow?{query:'none',admission:route.method==='GET'?'read':'write'} as const:storageRoute(route.path);
   const kind=recovery?'write':workflow?definition?.admission:hostedStorageAdmission(route.path,route.method),authorization=request.headers.get('authorization');
   if(u.origin!==apiOrigin||u.username||u.password||u.hash||!definition||!kind||
    (definition.query==='none'&&u.search)||request.signal.aborted||!storageId(pinned?.principalId)||!storageId(pinned?.sessionId)||
    !authorization||authorization.length>8200||!bearer.test(authorization)||typeof verify!=='function'||typeof work!=='function')return fail();
   if(inFlight>=STORAGE_REQUEST_BOUNDS.inFlight)return busy();
   inFlight++;
   const actor=Object.freeze({principalId:pinned.principalId,sessionId:pinned.sessionId});
   const deadline=AbortSignal.any([request.signal,AbortSignal.timeout(STORAGE_REQUEST_BOUNDS.deadlineMs)]);
   const closed=new AbortController(),signal=AbortSignal.any([deadline,closed.signal]);
   let active=false,heavyActive=false,open=true,failed=false,pending=false,calls=0,result:Response|undefined;
   function live(){if(!open||failed||signal.aborted)return fail();}
   async function liveActor(){
    live();
    const current=await withinStorageDeadline(signal,()=>verify(authorization!.slice(7),signal));
    live();if(!same(current,actor))return fail();
    return {...actor};
   }
   function transport(lane:StorageOutboundLane,http:typeof fetch):typeof fetch{
    live();
    if(typeof http!=='function'||!['identity','user-storage','provider'].includes(lane))return fail();
    return async(input,init)=>{
     let response:Response|undefined,entered=false;
     try{
      live();
      if(pending||++calls>STORAGE_REQUEST_BOUNDS.outbound)return fail();
      pending=true;entered=true;
      const max=recovery?workflowRecoveryOutboundLimit(project,recovery.kind,lane,input,init):workflow?workflowOutboundResponseLimit(project,lane,input,init,workflow.kind):storageOutboundResponseLimit(project,route,lane,input,init);
      if(lane!=='provider'&&new Headers(init?.headers).get('authorization')!==authorization)return fail();
      const operationSignal=AbortSignal.any([signal,...(init?.signal?[init.signal]:[])]);
      response=await withinStorageDeadline(operationSignal,()=>http(input,{...init,signal:operationSignal,redirect:'manual',cache:'no-store'}),cancel);
      live();
      if(response.status>=500)return fail();
      const output=await buffered(response,max,operationSignal);
      live();if(operationSignal.aborted)return fail();
      return output;
     }catch{
      // A lost acknowledgment does not prove no mutation. The durable SQL
      // spend remains held; this local scope cannot authorize a second write.
      failed=true;cancel(response);return fail();
     }finally{if(entered)pending=false;}
    };
   }
   try{
    await liveActor();
    if(actors.has(actor.principalId))return busy();
    if(definition.admission!=='local'&&heavy>=STORAGE_REQUEST_BOUNDS.heavy)return busy();
    actors.add(actor.principalId);active=true;
    if(definition.admission!=='local'){heavy++;heavyActive=true;}
    const context=Object.freeze({actor,signal,transport,verify:liveActor});
    result=await withinStorageDeadline(signal,()=>work(context),cancel);
    live();if(pending)return fail();
    // All candidates, including metadata-only approvals and ordinary storage,
    // must revalidate the pinned actor after work and before response release.
    await liveActor();
    live();if(pending)return fail();
    // Stop further transport use before consuming the application response.
    open=false;
    const max=recovery?(isConversationOperation(recovery.kind)?CONVERSATION_PAGE_BYTES:isAssignmentOperation(recovery.kind)?ASSIGNMENT_RESULT_BYTES:isStaffOperation(recovery.kind)?(isStaffLargeDetail('workflow.'+recovery.kind)?STAFF_DETAIL_BYTES:STAFF_PAGE_BYTES):isApplicantOperation(recovery.kind)?(isApplicantLargeDetail('workflow.'+recovery.kind)?APPLICANT_DETAIL_BYTES:APPLICANT_PAGE_BYTES):recovery.kind==='ownerVersionDetail'?OWNER_DETAIL_BYTES:recovery.kind==='recoveryJobs'||recovery.kind==='recoveryAssignedJobs'||recovery.kind==='closedReservationPage'||recovery.kind==='ownerRouteTargets'||recovery.kind==='ownerAllIncomingRoutes'?8192:4096):route.path.endsWith('/download')&&result.status===200?MAX_STAGED_BYTES:MAX_STORAGE_JSON_RESPONSE;
    const output=await buffered(result,max,signal);
    if(failed||pending||signal.aborted)return fail();
    return output;
   }catch(e){cancel(result);if(!failed&&!pending&&!signal.aborted&&e instanceof ApiError)throw e;return fail();}
   finally{
    open=false;closed.abort();
    if(active)actors.delete(actor.principalId);
    if(heavyActive)heavy--;
    inFlight--;
   }
  }
 });
}
