// Unregistered, storage-neutral transactional authority candidate.
// Port contract: execute callback synchronously exactly once in one isolated
// read/write transaction, resolve only after durable commit, reject uncertain
// acknowledgments. Never auto-retry a transaction or initialize missing state.
import {newAdmissionState,transitionAdmission,type AdmissionState,type AdmissionPolicy,type AdmissionCommand,type AdmissionLease} from './distributed-storage-admission.ts';
export type AdmissionTransaction={read:()=>unknown;write:(serialized:string)=>void};
export type AdmissionPersistence={transaction:(work:(tx:AdmissionTransaction)=>void)=>Promise<void>};
type Identity=Readonly<{authorityId:string;policy:AdmissionPolicy}>;
type RecordV1={version:1;authorityId:string;revision:number;state:AdmissionState};
type Result=ReturnType<typeof transitionAdmission>;
type Ordinary=Exclude<AdmissionCommand,{type:'inspect'}>;
type SettlementCommand=Extract<AdmissionCommand,{fence:number}>;
const unavailable=():never=>{throw Error('ADMISSION_AUTHORITY_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const exact=(x:unknown,keys:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===keys;
const bound=32768;
function identity(input:Identity):Identity{
 if(!exact(input,'authorityId,policy')||!uuid(input.authorityId))return unavailable();
 return Object.freeze({authorityId:input.authorityId,policy:newAdmissionState(input.policy,0).policy});
}
function encode(r:RecordV1){
 const raw=JSON.stringify(r);if(new TextEncoder().encode(raw).length>bound)return unavailable();return raw;
}
// Explicit offline provisioning helper only. Never invoked by an authority
// request or on missing data. The operator must prove the namespace is unused.
export function initialAdmissionRecord(input:Identity,now:number){
 const i=identity(input);return encode({version:1,authorityId:i.authorityId,revision:0,state:newAdmissionState(i.policy,now)});
}
function decode(raw:unknown,i:Identity):RecordV1{
 if(typeof raw!=='string'||raw.length>bound||new TextEncoder().encode(raw).length>bound)return unavailable();
 const r=JSON.parse(raw) as RecordV1;
 if(!exact(r,'authorityId,revision,state,version')||r.version!==1||r.authorityId!==i.authorityId||!Number.isSafeInteger(r.revision)||r.revision<0||r.revision>=Number.MAX_SAFE_INTEGER)return unavailable();
 const p=r.state?.policy;
 if(!p||p.storageLimit!==i.policy.storageLimit||p.cleanupLimit!==i.policy.cleanupLimit||p.leaseMs!==i.policy.leaseMs)return unavailable();
 // Reducer verifies entire persisted snapshot (including policy shape).
 return r;
}
const isInspection=(c:AdmissionCommand)=>c.type==='inspect';
const isSettlement=(c:AdmissionCommand)=>c.type==='settled'||c.type==='reconciled';
// Only a trusted server-owned verifier may authorize these transitions. It
// must establish canonical outcome AND no continuing execution for this exact
// lease/fence. A successful HTTP response or expired clock is not evidence.
// No concrete production verifier or endpoint is provided in this slice.
export type SettlementVerifier=(command:Readonly<SettlementCommand>,lease:AdmissionLease)=>Promise<boolean>;
export function createAdmissionAuthority(input:Identity,store:AdmissionPersistence,clock:()=>number,verifySettlement:SettlementVerifier){
 const i=identity(input);
 if(typeof store?.transaction!=='function'||typeof clock!=='function'||typeof verifySettlement!=='function')return unavailable();
 async function execute(command:AdmissionCommand,expected?:AdmissionLease):Promise<Result>{
  try{
   // Pin the exact command before awaiting trusted evidence or storage.
   const c=Object.freeze({...command}) as AdmissionCommand;
   if(isSettlement(c)&&!expected)return unavailable();
   let candidate:Result|undefined,calls=0,complete=false;
   await store.transaction(tx=>{
    if(++calls!==1||complete)return unavailable();
    const r=decode(tx.read(),i),now=clock();
    if(expected){
     const actual=r.state.leases.find(l=>l.leaseId===expected.leaseId);
     if(!actual||Object.keys(expected).some(k=>actual[k as keyof AdmissionLease]!==expected[k as keyof AdmissionLease]))return unavailable();
    }
    const next=transitionAdmission(r.state,c,now);
    if(expected&&next.code!=='released')return unavailable();
    tx.write(encode({version:1,authorityId:i.authorityId,revision:r.revision+1,state:next.state}));
    candidate=next;
   });
   complete=true;
   // Never expose a proposed grant if commit is failed or unacknowledged.
   if(calls!==1||!candidate)return unavailable();
   return candidate;
  }catch{return unavailable();}
 }
 return Object.freeze({
  // All entrypoints are INTERNAL, not public request handlers. A trusted
  // adapter must authenticate the caller and construct scope/lease IDs.
  async apply(command:Ordinary){
   if(!command||isSettlement(command)||isInspection(command))return unavailable();
   const r=await execute(command);return Object.freeze({code:r.code,lease:r.lease});
  },
  async settle(command:SettlementCommand){
   if(!command||!isSettlement(command))return unavailable();
   // Validate the exact lease and phase first, then perform independent
   // settlement proof outside the transaction. Compare the pinned lease again
   // atomically before release; concurrent renew/quarantine invalidates proof.
   try{
    const c=Object.freeze({...command}) as SettlementCommand;
    const checked=await execute({type:'inspect'});
    const proposal=transitionAdmission(checked.state,c,checked.state.clock);
    if(proposal.code!=='released')return Object.freeze({code:proposal.code});
    const lease=checked.state.leases.find(l=>l.leaseId===c.leaseId);
    if(!lease||await verifySettlement(c,lease)!==true)return unavailable();
    const r=await execute(c,lease);return Object.freeze({code:r.code});
   }catch{return unavailable();}
  },
  // Trusted internal observation only, not a dispatch grant. Uses the same
  // prepared transaction path (including expiry and journal checks).
  async observeActive(expected:AdmissionLease):Promise<AdmissionLease>{
   try{
    if(!exact(expected,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId')||expected.phase!=='active')return unavailable();
    const pinned=Object.freeze({...expected});
    const r=await execute({type:'inspect'});
    const lease=r.state.leases.find(l=>l.leaseId===pinned.leaseId);
    if(!lease||lease.phase!=='active'||Object.keys(pinned).some(k=>lease[k as keyof AdmissionLease]!==pinned[k as keyof AdmissionLease])||lease.expiresAt<=clock())return unavailable();
    return Object.freeze({...lease});
   }catch{return unavailable();}
  },
  // Operator-only inspection: do not expose identifiers in public discovery.
  async inspect(){
   const r=await execute({type:'inspect'});
   const count=(kind:'storage'|'cleanup')=>r.state.leases.filter(l=>(l.kind==='cleanup'?'cleanup':'storage')===kind);
   const storage=count('storage'),cleanup=count('cleanup');
   return Object.freeze({storage:storage.length,cleanup:cleanup.length,quarantined:r.state.leases.filter(l=>l.phase==='quarantined').length});
  }
 });
}
