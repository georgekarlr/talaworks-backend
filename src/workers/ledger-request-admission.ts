// Request-local execution capability, not a distributed lease or a proof
// of remote termination. PostgreSQL's existing attempt/dispatch ledger is
// the distributed authority for provider mutations and capacity holds.
// No Durable Object, password login, automatic replay or global request slot.
import {randomUUID} from 'node:crypto';
import {storageOutboundResponseLimit} from './user-storage-outbound-policy.ts';
import {collectStorageResponse} from './storage-response.ts';
import {hostedStorageAdmission} from './storage-routes.ts';
import type {StorageEdgeAdmission} from './storage-edge-admission.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
const fail=():never=>{throw Error('LEDGER_REQUEST_UNAVAILABLE');};
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const same=(a:VerifiedActor,b:VerifiedActor)=>a?.principalId===b.principalId&&a?.sessionId===b.sessionId;
type Lane='identity'|'user-storage'|'provider';
type Scope={open:boolean;failed:boolean;pending:boolean;calls:number;signal:AbortSignal;path:string;method:string;authorization?:string};
// These are application work bounds, not a provider plan/usage limit.
const REQUEST_DEADLINE_MS=120000;
const MAX_OUTBOUND_OPERATIONS=64;
export function createLedgerRequestAdmission(project:string){
 if(!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(project))return fail();
 const scopes=new WeakMap<Readonly<AdmissionLease>,Scope>();
 function live(s:Scope){if(!s.open||s.failed||s.signal.aborted)return fail();}
 const edge:StorageEdgeAdmission=Object.freeze({async run(kind,pinned,verify,signal,work,route){
  if(!route||hostedStorageAdmission(route.path,route.method)!==kind||!uuid(pinned?.principalId)||!uuid(pinned?.sessionId)||signal.aborted)return fail();
  const actor=Object.freeze({principalId:pinned.principalId,sessionId:pinned.sessionId});
  if(!same(await verify(),actor)||signal.aborted)return fail();
  const deadline=AbortSignal.any([signal,AbortSignal.timeout(REQUEST_DEADLINE_MS)]);
  // The historical edge interface calls this a lease. Its identity is
  // process-local and unforgeable through the WeakMap; fence=1 is not an
  // externally asserted SQL fence and must never be used as one.
  const lease=Object.freeze({...actor,kind,leaseId:randomUUID(),fence:1,phase:'active' as const,expiresAt:Date.now()+REQUEST_DEADLINE_MS});
  const s:Scope={open:true,failed:false,pending:false,calls:0,signal:deadline,path:route.path,method:route.method};
  scopes.set(lease,s);
  let result:Response|undefined;
  try{
   result=await work(lease,deadline);live(s);
   if(s.pending||result.bodyUsed||result.body?.locked)return fail();
   return result;
  }catch{void result?.body?.cancel().catch(()=>{});return fail();}
  finally{s.open=false;scopes.delete(lease);}
 }});
 function bind(lease:Readonly<AdmissionLease>,request:Request,actor:VerifiedActor){
  const s=scopes.get(lease)??fail(),authorization=request.headers.get('authorization');
  if(s.authorization!==undefined||!same(lease,actor)||new URL(request.url).pathname!==s.path||request.method!==s.method||
   !authorization||authorization.length>8200||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(authorization))return fail();
  live(s);s.authorization=authorization;
  function transport(lane:Lane,http:typeof fetch):typeof fetch{
   if(typeof http!=='function'||!['identity','user-storage','provider'].includes(lane))return fail();
   return async(input,init)=>{
    let response:Response|undefined,entered=false;
    try{
     live(s);if(s.pending||++s.calls>MAX_OUTBOUND_OPERATIONS)return fail();
     s.pending=true;entered=true;
     if(init?.redirect!=='manual'||init.cache!=='no-store')return fail();
     const max=storageOutboundResponseLimit(project,s,lane,input,init);
     if(lane!=='provider'&&new Headers(init?.headers).get('authorization')!==authorization)return fail();
     const signal=AbortSignal.any([s.signal,...(init?.signal?[init.signal]:[])]);
     if(signal.aborted)return fail();
     // Race even an injected transport which ignores cancellation. A late
     // remote mutation is never treated as absent: the prior SQL spend stays
     // charged and prevents another dispatch for that attempt.
     let rejectAbort=()=>{};
     const aborted=new Promise<never>((_,reject)=>{rejectAbort=()=>reject(Error('LEDGER_REQUEST_UNAVAILABLE'));});
     signal.addEventListener('abort',rejectAbort,{once:true});
     try{
      if(signal.aborted)return fail();
      const pending=Promise.resolve().then(()=>http(input,{...init,signal,redirect:'manual',cache:'no-store'})).then(r=>{
       if(signal.aborted||!s.open){void r.body?.cancel().catch(()=>{});return fail();}return r;
      });
      response=await Promise.race([pending,aborted]);
     }finally{signal.removeEventListener('abort',rejectAbort);}
     if(response.status<200||response.status>=300&&response.status<400||response.status>=500||response.headers.has('content-encoding'))return fail();
     const length=response.headers.get('content-length');
     if(length!==null&&(!/^(0|[1-9][0-9]{0,8})$/.test(length)||Number(length)>max))return fail();
     const data=await collectStorageResponse(response,max,length===null?null:Number(length),signal);
     live(s);if(signal.aborted)return fail();
     const headers=new Headers(response.headers);headers.set('content-length',String(data.length));
     return new Response(response.status===204||response.status===205?null:data,{status:response.status,headers});
    }catch{
     // No retry or inferred completion. A provider dispatch already spent
     // in SQL is still held even when this request can no longer record it.
     s.failed=true;void response?.body?.cancel().catch(()=>{});return fail();
    }finally{if(entered)s.pending=false;}
   };
  }
  return Object.freeze({signal:s.signal,transport});
 }
 return Object.freeze({edge,bind});
}
