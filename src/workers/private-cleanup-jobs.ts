// Private, owner-scoped cleanup job registry. No public endpoint, implicit
// initialization, retry, job deletion or release of a bound target.
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {HostedCleanupKind} from './hosted-execution-broker.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
const fail=():never=>{throw Error('PRIVATE_CLEANUP_JOB_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const int=(x:unknown,min=0):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<Number.MAX_SAFE_INTEGER;
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
export type CleanupApproval=Readonly<{jobId:string;kind:HostedCleanupKind;targetId:string;destinationId:string;fingerprint:string;manifestDigest:string;actor:VerifiedActor;approvedBy:string;expiresAt:number}>;
type Bound=Readonly<{leaseId:string;fence:number;expiresAt:number;assertionId:string}>;
type Row=Readonly<{approval:CleanupApproval;bound:Bound|null}>;
type State=Readonly<{version:1;authorityId:string;epoch:number;clock:number;jobs:readonly Row[]}>;
function approval(a:CleanupApproval):CleanupApproval{
 if(!exact(a,'actor,approvedBy,destinationId,expiresAt,fingerprint,jobId,kind,manifestDigest,targetId')||
 !uuid(a.jobId)||!uuid(a.targetId)||!uuid(a.destinationId)||!hash(a.fingerprint)||!hash(a.manifestDigest)||
 !uuid(a.approvedBy)||!int(a.expiresAt,1)||!['applicant','output','multipart'].includes(a.kind)||
 !exact(a.actor,'principalId,sessionId')||!uuid(a.actor.principalId)||!uuid(a.actor.sessionId)||a.approvedBy===a.actor.principalId)return fail();
 return Object.freeze({jobId:a.jobId,kind:a.kind,targetId:a.targetId,destinationId:a.destinationId,fingerprint:a.fingerprint,
 manifestDigest:a.manifestDigest,actor:Object.freeze({principalId:a.actor.principalId,sessionId:a.actor.sessionId}),approvedBy:a.approvedBy,expiresAt:a.expiresAt});
}
function checked(s:State,id:string,epoch:number):State{
 if(!uuid(id)||!int(epoch,1)||!exact(s,'authorityId,clock,epoch,jobs,version')||s.version!==1||s.authorityId!==id||s.epoch!==epoch||
 !int(s.clock)||!Array.isArray(s.jobs)||s.jobs.length>32)return fail();
 const ids=new Set<string>(),targets=new Set<string>(),leases=new Set<string>(),assertions=new Set<string>();
 const jobs=s.jobs.map(r=>{
  if(!exact(r,'approval,bound'))return fail();
  const a=approval(r.approval),b=r.bound;
  if(ids.has(a.jobId)||targets.has(a.targetId))return fail();ids.add(a.jobId);targets.add(a.targetId);
  if(b!==null){
   if(!exact(b,'assertionId,expiresAt,fence,leaseId')||!uuid(b.leaseId)||!uuid(b.assertionId)||!int(b.fence,1)||
   !int(b.expiresAt,1)||b.expiresAt>a.expiresAt||leases.has(b.leaseId)||assertions.has(b.assertionId))return fail();
   leases.add(b.leaseId);assertions.add(b.assertionId);
  }
  return Object.freeze({approval:a,bound:b===null?null:Object.freeze({leaseId:b.leaseId,fence:b.fence,expiresAt:b.expiresAt,assertionId:b.assertionId})});
 });
 return Object.freeze({version:1,authorityId:id,epoch,clock:s.clock,jobs:Object.freeze(jobs)});
}
// Explicit offline genesis for independently approved jobs only. Approval
// ceremony and actual administrator authority must be established by host.
// No runtime minting, no replacement of existing records.
export function initialPrivateCleanupJobs(authorityId:string,epoch:number,now:number,approved:readonly CleanupApproval[]=[]){
 if(!Array.isArray(approved)||approved.some(a=>a.expiresAt<=now))return fail();
 return JSON.stringify(checked({version:1,authorityId,epoch,clock:now,jobs:approved.map(a=>({approval:a,bound:null}))},authorityId,epoch));
}
export function createPrivateCleanupJobs(authorityId:string,epoch:number,store:AdmissionPersistence,clock=Date.now){
 if(!uuid(authorityId)||!int(epoch,1)||typeof store?.transaction!=='function'||typeof clock!=='function')return fail();
 async function change<T>(fn:(s:State,now:number)=>{next:State;value:T}){
  let result:{next:State;value:T}|undefined,called=false,closed=false;
  try{
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    const raw=tx.read();
    if(typeof raw!=='string'||raw.length>32768)return fail();
    const s=checked(JSON.parse(raw),authorityId,epoch),now=clock();
    if(JSON.stringify(s)!==raw||!int(now,s.clock))return fail();
    result=fn(s,now);tx.write(JSON.stringify(checked(result.next,authorityId,epoch)));
   });
   if(!called||!result)return fail();return result.value;
  }catch{return fail();}finally{closed=true;}
 }
 const row=(s:State,id:string)=>{const r=s.jobs.find(j=>j.approval.jobId===id);if(!r)return fail();return r;};
 return Object.freeze({
  resolve(jobId:string){if(!uuid(jobId))return fail();return change((s,now)=>{
   const r=row(s,jobId);if(r.bound||r.approval.expiresAt<=now)return fail();
   return {next:s,value:r.approval};
  });},
  bind(input:CleanupApproval,lease:Readonly<AdmissionLease>,assertionId:string){
   const a=approval(input),l=Object.freeze({...lease});
   if(!uuid(assertionId)||!exact(l,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId')||
   l.kind!=='cleanup'||l.phase!=='active'||!uuid(l.leaseId)||!int(l.fence,1)||!int(l.expiresAt,1)||
   l.principalId!==a.actor.principalId||l.sessionId!==a.actor.sessionId||l.expiresAt>a.expiresAt)return fail();
   return change((s,now)=>{
    const r=row(s,a.jobId);
    if(r.bound||JSON.stringify(r.approval)!==JSON.stringify(a)||l.expiresAt<=now||a.expiresAt<=now||
    s.jobs.some(j=>j.bound?.leaseId===l.leaseId||j.bound?.assertionId===assertionId))return fail();
    const bound=Object.freeze({leaseId:l.leaseId,fence:l.fence,expiresAt:l.expiresAt,assertionId});
    return {next:{...s,clock:now,jobs:s.jobs.map(j=>j===r?{approval:a,bound}:j)},value:true as const};
   });
  },
  // Internal evidence reader, including expired bindings. Not permission to
  // dispatch or release. Exact job/lease association survives uncertainty.
  bound(leaseId:string){
   if(!uuid(leaseId))return fail();
   return change(s=>{const r=s.jobs.find(j=>j.bound?.leaseId===leaseId);if(!r?.bound)return fail();return {next:s,value:Object.freeze({approval:r.approval,bound:r.bound})};});
  }
 });
}
