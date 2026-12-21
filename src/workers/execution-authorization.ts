// Unregistered intent authorization candidate. No provider dispatch, bearer
// permit, settlement, release or production wiring. Double observations do
// NOT constitute atomic cross-store fencing; a future broker must serialize
// dispatch against authority changes and the durable recovery barrier.
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {createAdmissionAuthority} from './distributed-admission-authority.ts';
import type {createExecutionLedger,ExecutionScope} from './execution-recovery-ledger.ts';
type Authority=Pick<ReturnType<typeof createAdmissionAuthority>,'observeActive'>;
type Ledger=Pick<ReturnType<typeof createExecutionLedger>,'apply'|'inspect'>;
type Epoch=Readonly<{authorityId:string;epoch:number}>;
type Witness=()=>Promise<Epoch>;
const fail=():never=>{throw Error('EXECUTION_AUTHORIZATION_UNAVAILABLE');};
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const positive=(n:unknown):n is number=>typeof n==='number'&&Number.isSafeInteger(n)&&n>0;
function sameLease(a:AdmissionLease,b:AdmissionLease){
 return exact(a,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId')&&Object.keys(b).every(k=>a[k as keyof AdmissionLease]===b[k as keyof AdmissionLease]);
}
function expected(s:ExecutionScope):AdmissionLease{
 return Object.freeze({leaseId:s.leaseId,fence:s.fence,principalId:s.principalId,sessionId:s.sessionId,kind:s.kind,expiresAt:s.expiresAt,phase:'active'});
}
export function createExecutionAuthorization(identity:Epoch,authority:Authority,ledger:Ledger,witness:Witness,clock:()=>number){
 if(!exact(identity,'authorityId,epoch')||!uuid(identity.authorityId)||!positive(identity.epoch)||typeof authority?.observeActive!=='function'||typeof ledger?.apply!=='function'||typeof ledger?.inspect!=='function'||typeof witness!=='function'||typeof clock!=='function')return fail();
 const pinned=Object.freeze({...identity});
 function pin(s:ExecutionScope){
  if(!exact(s,'authorityId,epoch,expiresAt,fence,intentDigest,kind,leaseId,manifestDigest,method,path,principalId,sessionId')||s.authorityId!==pinned.authorityId||s.epoch!==pinned.epoch||!positive(s.expiresAt)||!positive(s.fence)||!uuid(s.leaseId)||!uuid(s.principalId)||!uuid(s.sessionId)||!hash(s.manifestDigest)||!hash(s.intentDigest)||!['read','write','cleanup'].includes(s.kind))return fail();
  // Remaining route/framing validation belongs to the ledger reducer.
  return Object.freeze({...s});
 }
 function time(s:ExecutionScope){
  const now=clock();if(!Number.isSafeInteger(now)||now<0||now>=s.expiresAt)return fail();
 }
 async function checkEpoch(){
  const e=await witness();
  if(!exact(e,'authorityId,epoch')||e.authorityId!==pinned.authorityId||e.epoch!==pinned.epoch)return fail();
 }
 async function check(s:ExecutionScope){
  time(s);await checkEpoch();
  const l=expected(s);if(!sameLease(await authority.observeActive(l),l))return fail();
  await checkEpoch();time(s);
 }
 async function record(s:ExecutionScope,sequence?:number,intentDigest?:string){
  try{
   const ref=pin(s);
   if(sequence!==undefined&&(!positive(sequence)||sequence>64||!hash(intentDigest)))return fail();
   await check(ref);
   const state=await ledger.apply(sequence===undefined?{type:'register',scope:ref}:{type:'start',scope:ref,sequence,intentDigest:intentDigest!});
   // Intent may already be durable if any later check fails. Do not
   // roll back, repeat, release or report a usable execution grant.
   await check(ref);
   const current=await ledger.inspect();
   if(current.barrier||current.revision!==state.revision||JSON.stringify(current)!==JSON.stringify(state))return fail();
   time(ref);
   return Object.freeze({code:'recorded-not-dispatchable' as const,revision:state.revision});
  }catch{return fail();}
 }
 return Object.freeze({
  register:(s:ExecutionScope)=>record(s),
  start:(s:ExecutionScope,sequence:number,intentDigest:string)=>{
   if(!positive(sequence)||!hash(intentDigest))return Promise.reject(Error('EXECUTION_AUTHORIZATION_UNAVAILABLE'));
   return record(s,sequence,intentDigest);
  }
 });
}
