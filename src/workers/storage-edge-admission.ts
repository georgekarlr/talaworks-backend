// Internal opt-in candidate only. No environment or public-header selection.
// The authority must have an independent settlement verifier. No successful
// response, elapsed deadline or local cancellation is itself such proof.
import {createAdmissionLifecycle} from './admission-lifecycle.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
type Authority=Parameters<typeof createAdmissionLifecycle>[0];
type Verify=()=>Promise<VerifiedActor>;
// Optional internal evidence classifier for exactly one existing public error.
// The classifier must independently establish a definitive no-effect outcome
// for the exact lease and route. The authority still verifies settlement
// independently, including cessation, before any response is returned.
export type DefinitiveTransferError=Readonly<{status:409;error:'ATTACHMENT_TRANSFER_UNCONFIRMED'}>;
export type VerifyDefinitiveTransferError=(lease:Readonly<AdmissionLease>,outcome:DefinitiveTransferError,signal:AbortSignal)=>Promise<boolean>;
async function definitiveTransferError(response:Response,lease:Readonly<AdmissionLease>,signal:AbortSignal,verify:VerifyDefinitiveTransferError){
 if(lease.kind!=='write'||response.status!==409||response.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json'||response.headers.has('content-encoding')||signal.aborted)return false;
 // The dispatcher already collects bounded responses. Keep this secondary
 // classifier narrowly bounded as well and refuse any noncanonical body.
 const length=response.headers.get('content-length');
 if(length===null||! /^(?:[1-9][0-9]?)$/.test(length)||Number(length)>96)return false;
 try{
  const body=await response.clone().text();
  if(new TextEncoder().encode(body).length!==Number(length)||body.length>96||signal.aborted)return false;
  const value=JSON.parse(body);
  if(!value||Object.keys(value).join(',')!=='error'||value.error!=='ATTACHMENT_TRANSFER_UNCONFIRMED')return false;
  const outcome=Object.freeze({status:409,error:'ATTACHMENT_TRANSFER_UNCONFIRMED'} as const);
  return await verify(lease,outcome,signal)===true&&!signal.aborted;
 }catch{return false;}
}
export type StorageEdgeAdmission=Readonly<{
 run:(kind:'read'|'write',actor:VerifiedActor,verify:Verify,signal:AbortSignal,work:(lease:Readonly<AdmissionLease>,signal:AbortSignal)=>Promise<Response>)=>Promise<Response>;
}>;
export function createStorageEdgeAdmission(authority:Authority,clock=Date.now,verifyDefinitiveError?:VerifyDefinitiveTransferError):StorageEdgeAdmission{
 if(typeof authority?.apply!=='function'||typeof authority?.settle!=='function'||verifyDefinitiveError!==undefined&&typeof verifyDefinitiveError!=='function')throw Error('ADMISSION_EDGE_UNAVAILABLE');
 return Object.freeze({
  async run(kind,pinned,verify,signal,work){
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
     if(deadline.aborted||!buffered.ok&&(!verifyDefinitiveError||!await definitiveTransferError(buffered,lease,deadline,verifyDefinitiveError)))throw Error('ADMISSION_EDGE_UNAVAILABLE');
     return buffered;
    });
   }catch(e){
    if(buffered?.body)void buffered.body.cancel().catch(()=>{});
    throw e;
   }
  }
 });
}
