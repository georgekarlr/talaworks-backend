// Option B request admission ONLY. Independent of canonical physical quota,
// provider dispatch permissions and evidence. Never authorize storage release.
// Private SQLite Durable Object state; no public route or default initialization.
import {newAdmissionState,transitionAdmission,type AdmissionState,type AdmissionLease} from './distributed-storage-admission.ts';
import {durableAdmissionPersistence,type AdmissionObjectStorage} from './durable-admission-persistence.ts';
import {collectStorageResponse} from './storage-response.ts';
const fail=():never=>{throw Error('CANONICAL_REQUEST_AUTHORITY_UNAVAILABLE');};
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const exact=(v:unknown,k:string)=>!!v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).sort().join(',')===k;
type Policy=Readonly<{authorityId:string;limit:number;leaseMs:number}>;
type RecordV2={version:2;authorityId:string;revision:number;state:AdmissionState};
type Acquire=Readonly<{action:'acquire';leaseId:string;principalId:string;sessionId:string;kind:'read'|'write'}>;
type Existing=Readonly<{action:'observe'|'complete'|'quarantine';lease:AdmissionLease}>;
type Command=Acquire|Existing;
const internalOrigin='https://canonical-request-admission.internal';
function policy(p:Policy){
 if(!exact(p,'authorityId,leaseMs,limit')||!uuid(p.authorityId)||!Number.isInteger(p.limit)||p.limit<1||p.limit>2||
 !Number.isInteger(p.leaseMs)||p.leaseMs<1000||p.leaseMs>300000)return fail();
 return Object.freeze({...p});
}
function encode(r:RecordV2){const raw=JSON.stringify(r);if(new TextEncoder().encode(raw).length>32768)return fail();return raw;}
// Offline provisioning payload only. Never initialize missing state during
// fetch, or seed a restored/previously used object. Operator proof required.
export function initialCanonicalRequestRecord(input:Policy,now:number){
 const p=policy(input);
 return encode({version:2,authorityId:p.authorityId,revision:0,state:newAdmissionState({storageLimit:p.limit,cleanupLimit:1,leaseMs:p.leaseMs},now)});
}
export function createCanonicalRequestAuthority(input:Policy,storage:AdmissionObjectStorage,clock=Date.now){
 const p=policy(input),store=durableAdmissionPersistence(storage);
 return async function apply(raw:unknown){
  if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
  const c=raw as Command;
  if(c.action==='acquire'){
   if(!exact(c,'action,kind,leaseId,principalId,sessionId')||!uuid(c.leaseId)||!uuid(c.principalId)||!uuid(c.sessionId)||!['read','write'].includes(c.kind))return fail();
  }else if(!exact(c,'action,lease')||!['observe','complete','quarantine'].includes(c.action)||
   !exact(c.lease,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId')||c.lease.phase!=='active'||
   !['read','write'].includes(c.lease.kind)||!uuid(c.lease.leaseId)||!uuid(c.lease.principalId)||!uuid(c.lease.sessionId)||
   !Number.isSafeInteger(c.lease.fence)||c.lease.fence<1||!Number.isSafeInteger(c.lease.expiresAt))return fail();
  // Snapshot input before the transaction; private caller cannot change
  // scope during asynchronous commit acknowledgment.
  const command=JSON.parse(JSON.stringify(c)) as Command;
  let reply:unknown,executed=false;
  await store.transaction(tx=>{
   if(executed)return fail();executed=true;
   const serialized=tx.read();
   if(typeof serialized!=='string'||serialized.length>32768)return fail();
   const r=JSON.parse(serialized) as RecordV2;
   if(!exact(r,'authorityId,revision,state,version')||r.version!==2||r.authorityId!==p.authorityId||
    !Number.isSafeInteger(r.revision)||r.revision<0||r.revision>=Number.MAX_SAFE_INTEGER-1||
    r.state?.policy?.storageLimit!==p.limit||r.state.policy.cleanupLimit!==1||r.state.policy.leaseMs!==p.leaseMs||
    !Array.isArray(r.state.leases)||r.state.leases.some(l=>l.kind==='cleanup'))return fail();
   const now=clock(),checked=transitionAdmission(r.state,{type:'inspect'},now);
   let state=checked.state;
   if(command.action==='acquire'){
    const {leaseId,principalId,sessionId,kind}=command;
    const grant=transitionAdmission(state,{type:'acquire',leaseId,principalId,sessionId,kind},now);
    state=grant.state;
    if(grant.code==='denied'){reply={code:'denied'};}
    else if(grant.code==='granted'&&grant.lease){
     const begun=transitionAdmission(state,{type:'begin',leaseId,principalId,sessionId,kind,fence:grant.lease.fence},now);
     if(begun.code!=='begun'||!begun.lease)return fail();
     state=begun.state;reply={code:'active',lease:begun.lease};
    }else return fail();
   }else{
    const l=command.lease,actual=state.leases.find(x=>x.leaseId===l.leaseId);
    if(!actual||actual.fence!==l.fence||actual.principalId!==l.principalId||actual.sessionId!==l.sessionId||
     actual.kind!==l.kind||actual.expiresAt!==l.expiresAt)return fail();
    const ref={leaseId:l.leaseId,fence:l.fence,principalId:l.principalId,sessionId:l.sessionId,kind:l.kind};
    if(command.action==='observe'){
     if(actual.phase!=='active'||actual.expiresAt<=now)return fail();
     reply={code:'active',lease:actual};
    }else{
     // Only the trusted request owner may attest local completion after
     // revoking its transports and draining all responses. This is NOT
     // independent provider termination evidence or storage settlement.
     const next=transitionAdmission(state,{type:command.action==='complete'?'settled':'uncertain',...ref},now);
     if(next.code!==(command.action==='complete'?'released':'quarantined'))return fail();
     state=next.state;reply={code:next.code};
    }
   }
   tx.write(encode({version:2,authorityId:p.authorityId,revision:r.revision+1,state}));
  });
  if(!executed||!reply)return fail();return reply;
 };
}
type Bindings=Readonly<Record<string,unknown>>;
// Export for a FUTURE private single-object binding, not registered by the
// production entrypoint. No browser route, bootstrap, reset, alarm or TTL.
// All calls must originate from the exclusive reviewed serving Worker.
export class CanonicalRequestAdmissionObject{
 private apply:ReturnType<typeof createCanonicalRequestAuthority>;
 private authorityId:string;
 constructor(state:{storage:AdmissionObjectStorage;id:{toString:()=>string}},env:Bindings){
  const authorityId=env.TALAWORKS_CANONICAL_ADMISSION_ID,limit=env.TALAWORKS_CANONICAL_ADMISSION_LIMIT,leaseMs=env.TALAWORKS_CANONICAL_ADMISSION_LEASE_MS;
  if(!uuid(authorityId)||typeof limit!=='string'||! /^(1|2)$/.test(limit)||typeof leaseMs!=='string'||! /^[1-9][0-9]{3,5}$/.test(leaseMs))return fail();
  const expected=env.TALAWORKS_CANONICAL_ADMISSION_OBJECT_ID;
  if(typeof expected!=='string'||! /^[0-9a-f]{64}$/.test(expected)||state.id?.toString()!==expected)return fail();
  this.authorityId=authorityId;
  this.apply=createCanonicalRequestAuthority({authorityId,limit:Number(limit),leaseMs:Number(leaseMs)},state.storage);
 }
 async fetch(request:Request){
  const headers={'cache-control':'no-store','content-type':'application/json'};
  try{
   const u=new URL(request.url);
   if(u.origin!==internalOrigin||u.pathname!=='/transition'||u.search||request.method!=='POST'||request.headers.get('content-type')!=='application/json'||request.headers.has('content-encoding')||!request.body)return fail();
   const bytes=await collectStorageResponse(new Response(request.body),2048,null,AbortSignal.any([request.signal,AbortSignal.timeout(5000)]));
   const envelope=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
   if(!exact(envelope,'authorityId,command,version')||envelope.version!==2||envelope.authorityId!==this.authorityId)return fail();
   const result=await this.apply(envelope.command);
   return Response.json({version:2,authorityId:this.authorityId,result},{headers});
  }catch{return Response.json({error:'ADMISSION_UNAVAILABLE'},{status:503,headers});}
 }
}
