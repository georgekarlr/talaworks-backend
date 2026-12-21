// Internal opt-in candidate only. No environment or public-header selection.
// The authority must have an independent settlement verifier. No successful
// response, elapsed deadline or local cancellation is itself such proof.
import {createAdmissionLifecycle} from './admission-lifecycle.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import {storageRoute} from './storage-routes.ts';
import {collectStorageResponse} from './storage-response.ts';
type Authority=Parameters<typeof createAdmissionLifecycle>[0];
type Verify=()=>Promise<VerifiedActor>;
// Internal route-scoped classification. Neither a status nor a matching body
// proves a no-effect result. Both independent classification and the authority
// settlement verifier must accept evidence for the same lease and operation.
export type StorageErrorScope=Readonly<{path:string;method:string}>;
export type DefinitiveStorageError=Readonly<
 {status:409;error:'ATTACHMENT_TRANSFER_UNCONFIRMED'}|
 {status:403;error:'ATTACHMENT_READ_UNAVAILABLE'}|
 {status:400;error:'INVALID_REQUEST'}
>;
export type VerifyDefinitiveStorageError=(lease:Readonly<AdmissionLease>,outcome:DefinitiveStorageError,signal:AbortSignal,scope:StorageErrorScope)=>Promise<boolean>;
function eligibleError(scope:StorageErrorScope|undefined,kind:AdmissionLease['kind'],status:number):DefinitiveStorageError|undefined{
 if(!scope)return;
 const route=storageRoute(scope.path);
 if(!route||route.admission!==kind||!route.methods.includes(scope.method))return;
 if(kind==='write'&&scope.method==='POST'&&scope.path.endsWith('/transfer')&&status===409)return {status:409,error:'ATTACHMENT_TRANSFER_UNCONFIRMED'};
 if(kind==='read'&&scope.method==='GET'&&scope.path.endsWith('/download')&&status===403)return {status:403,error:'ATTACHMENT_READ_UNAVAILABLE'};
 // Multipart status is read-only; validation after a part status check is
 // not by itself proof that no part mutation has happened.
 if(kind==='write'&&scope.method==='POST'&&(route.feature==='multipart'||route.feature==='staffMultipart')&&scope.path.endsWith('/part')&&status===400)return {status:400,error:'INVALID_REQUEST'};
}
async function definitiveStorageError(response:Response,lease:Readonly<AdmissionLease>,signal:AbortSignal,verify:VerifyDefinitiveStorageError,scope?:StorageErrorScope){
 const outcome=eligibleError(scope,lease.kind,response.status);
 if(!scope||!outcome||response.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json'||response.headers.has('content-encoding')||signal.aborted)return false;
 const length=response.headers.get('content-length');
 if(length===null||! /^(?:[1-9][0-9]?)$/.test(length)||Number(length)>96)return false;
 try{
  const bytes=await collectStorageResponse(response.clone(),96,Number(length),signal);
  // Require the exact existing canonical error representation, including
  // rejection of duplicate keys and extra data; do not parse arbitrary JSON.
  if(new TextDecoder('utf-8',{fatal:true,ignoreBOM:true}).decode(bytes)!==JSON.stringify({error:outcome.error})||signal.aborted)return false;
  return await verify(lease,Object.freeze(outcome),signal,scope)===true&&!signal.aborted;
 }catch{return false;}
}
export type StorageEdgeAdmission=Readonly<{
 run:(kind:'read'|'write',actor:VerifiedActor,verify:Verify,signal:AbortSignal,work:(lease:Readonly<AdmissionLease>,signal:AbortSignal)=>Promise<Response>,scope?:StorageErrorScope)=>Promise<Response>;
}>;
export function createStorageEdgeAdmission(authority:Authority,clock=Date.now,verifyDefinitiveError?:VerifyDefinitiveStorageError):StorageEdgeAdmission{
 if(typeof authority?.apply!=='function'||typeof authority?.settle!=='function'||verifyDefinitiveError!==undefined&&typeof verifyDefinitiveError!=='function')throw Error('ADMISSION_EDGE_UNAVAILABLE');
 return Object.freeze({
  async run(kind,pinned,verify,signal,work,scope){
   const errorScope=scope===undefined?undefined:Object.freeze({path:scope.path,method:scope.method});
   const expected=Object.freeze({principalId:pinned.principalId,sessionId:pinned.sessionId});
   const lifecycle=createAdmissionLifecycle(authority,async()=>{
    const actual=await verify();
    if(actual?.principalId!==expected.principalId||actual?.sessionId!==expected.sessionId)throw Error('ADMISSION_EDGE_UNAVAILABLE');
    return expected;
   },clock);
   let buffered:Response|undefined;
   try{
    return await lifecycle(kind,signal,async(lease,deadline)=>{
     buffered=await work(lease,deadline);
     // An application error can follow an uncertain mutation. Only a narrow,
     // independently classified no-effect result may proceed to settlement;
     // the default remains quarantine for every non-success response.
     if(deadline.aborted||!buffered.ok&&(!verifyDefinitiveError||!await definitiveStorageError(buffered,lease,deadline,verifyDefinitiveError,errorScope)))throw Error('ADMISSION_EDGE_UNAVAILABLE');
     return buffered;
    });
   }catch(e){
    if(buffered?.body)void buffered.body.cancel().catch(()=>{});
    throw e;
   }
  }
 });
}
