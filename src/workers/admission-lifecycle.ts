// Server-owned candidate only. No public route or production registration.
import {randomUUID} from 'node:crypto';
import type {createAdmissionAuthority} from './distributed-admission-authority.ts';
import type {AdmissionKind,AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
type Authority=Pick<ReturnType<typeof createAdmissionAuthority>,'apply'|'settle'>;
type Verify=()=>Promise<VerifiedActor>;
type Work<T>=(lease:Readonly<AdmissionLease>,signal:AbortSignal)=>Promise<T>;
const fail=():never=>{throw Error('ADMISSION_LIFECYCLE_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
function actor(a:VerifiedActor){if(!uuid(a?.principalId)||!uuid(a?.sessionId))return fail();return Object.freeze({principalId:a.principalId,sessionId:a.sessionId});}
function same(a:VerifiedActor,b:VerifiedActor){return a.principalId===b.principalId&&a.sessionId===b.sessionId;}
type Ref={leaseId:string;fence:number;principalId:string;sessionId:string;kind:AdmissionKind};
function receipt(l:AdmissionLease|undefined,scope:{principalId:string;sessionId:string;leaseId:string;kind:AdmissionKind},phase:'reserved'|'active',clock:()=>number,fence?:number):AdmissionLease{
 if(!l||Object.keys(l).sort().join(',')!=='expiresAt,fence,kind,leaseId,phase,principalId,sessionId'||l.leaseId!==scope.leaseId||l.kind!==scope.kind||!same(l,scope)||l.phase!==phase||!Number.isSafeInteger(l.fence)||l.fence<1||fence!==undefined&&l.fence!==fence||!Number.isSafeInteger(l.expiresAt)||l.expiresAt<=clock())return fail();
 return Object.freeze({...l});
}
export class AdmissionBusy extends Error{constructor(){super('ADMISSION_BUSY');}}
// verify is the existing trusted actor verification callback, not caller JSON.
// Work MUST observe the signal and settle all provider execution before
// returning. The independent authority verifier must prove that fact; neither
// a returned value nor elapsed timeout constitutes proof by itself.
// Internal shared lifecycle. Only purpose-specific factories below expose it.
function createPurposeLifecycle(authority:Authority,verify:Verify,allowed:readonly AdmissionKind[],clock:()=>number,makeId:()=>string){
 if(typeof authority?.apply!=='function'||typeof authority?.settle!=='function'||typeof verify!=='function')return fail();
 return async function run<T>(kind:AdmissionKind,signal:AbortSignal,work:Work<T>):Promise<T>{
  if(!allowed.includes(kind)||signal.aborted||typeof work!=='function')return fail();
  const pinned=actor(await verify()),leaseId=makeId();
  if(!uuid(leaseId)||signal.aborted)return fail();
  const scope={...pinned,leaseId,kind};
  let ref:Ref|undefined,beginAttempted=false,finished=false;
  try{
   const grant=await authority.apply({type:'acquire',...scope});
   if(grant.code==='denied')throw new AdmissionBusy();
   if(grant.code!=='granted')return fail();
   const reserved=receipt(grant.lease,scope,'reserved',clock);
   ref={...scope,fence:reserved.fence};
   if(signal.aborted||!same(pinned,actor(await verify()))||signal.aborted)return fail();
   // If acknowledgment is lost, begin may have committed. Never use the
   // unused-release path after even attempting begin.
   beginAttempted=true;
   const begun=await authority.apply({type:'begin',...ref});
   if(begun.code!=='begun')return fail();
   const lease=receipt(begun.lease,scope,'active',clock,ref.fence);
   if(signal.aborted||!same(pinned,actor(await verify()))||signal.aborted||lease.expiresAt<=clock())return fail();
   // No auto-renewal. Stop admitting work once the acknowledged lease expires.
   // The work callback is cooperative; abort is not proof of remote termination.
   const remaining=lease.expiresAt-clock();
   if(!Number.isSafeInteger(remaining)||remaining<1||remaining>300000)return fail();
   const deadline=AbortSignal.any([signal,AbortSignal.timeout(remaining)]);
   if(deadline.aborted)return fail();
   const value=await work(lease,deadline);
   if(deadline.aborted||lease.expiresAt<=clock())return fail();
   const settled=await authority.settle({type:'settled',...ref});
   if(settled.code!=='released')return fail();
   finished=true;return value;
  }catch(e){
   if(ref&&!finished){
    // Unknown acquisition has no usable receipt: authority retains it.
    // Unknown begin/operation/settlement remains quarantined if still present.
    // Do not retry work or infer settlement from a status/error.
    try{await authority.apply({type:beginAttempted?'uncertain':'release_unused',...ref});}catch{}
   }
   if(e instanceof AdmissionBusy&&!ref)throw e;
   return fail();
  }
 };
}

// Ordinary storage callers cannot select the cleanup lane.
export function createAdmissionLifecycle(authority:Authority,verify:Verify,clock=Date.now,makeId=randomUUID){
 const run=createPurposeLifecycle(authority,verify,['read','write'],clock,makeId);
 return <T>(kind:'read'|'write',signal:AbortSignal,work:Work<T>)=>run(kind,signal,work);
}
// Private operator-only callers must independently verify the exact job and
// operator session. This is admission, not permission to delete an object.
export function createCleanupAdmissionLifecycle(authority:Authority,verify:Verify,clock=Date.now,makeId=randomUUID){
 const run=createPurposeLifecycle(authority,verify,['cleanup'],clock,makeId);
 return <T>(signal:AbortSignal,work:Work<T>)=>run('cleanup',signal,work);
}
