// Source-only private anchored retention of signed non-bearer evidence.
// Never mint a proof, recover by replay, delete records or release a lease.
// All operations must use the current exclusive owner's evidence port.
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import type {ExecutionScope} from './execution-recovery-ledger.ts';
import type {WitnessIdentity} from './monotonic-recovery-witness.ts';
import {hostedScopeDigest} from './hosted-dispatch-gate.ts';
import {recoveryChallengeDigest,recoveryDigest,type RecoveryChallenge,type RecoveryEvidencePair} from './hosted-recovery-evidence.ts';
const fail=():never=>{throw Error('HOSTED_RECOVERY_RETENTION_UNAVAILABLE');};
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const int=(x:unknown,min=0):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<Number.MAX_SAFE_INTEGER;
const token=(x:unknown):x is string=>typeof x==='string'&&x.length<=8192&&/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(x);
const bytes=(s:string)=>new TextEncoder().encode(s).byteLength;
type Proof=Readonly<{proofDigest:string;expiresAt:number}>;
type Phase='certification-recorded'|'settlement-authorized'|'release-acknowledged';
type Row=Readonly<{challenge:RecoveryChallenge;pair:RecoveryEvidencePair;proofDigest:string;expiresAt:number;recordedAt:number;
 phase:Phase;sealedDigest:string|null;settlementType:'settled'|'reconciled'|null;authorizedAt:number|null;releasedAt:number|null}>;
type State=Readonly<{version:1;authorityId:string;epoch:number;clock:number;records:readonly Row[]}>;
function pinChallenge(c:RecoveryChallenge,id:WitnessIdentity){
 recoveryChallengeDigest(c);
 if(c.scope.authorityId!==id.authorityId||c.scope.epoch!==id.epoch)return fail();
 const s=c.scope;
 const scope=Object.freeze({authorityId:s.authorityId,epoch:s.epoch,leaseId:s.leaseId,fence:s.fence,
  principalId:s.principalId,sessionId:s.sessionId,kind:s.kind,method:s.method,path:s.path,manifestDigest:s.manifestDigest,
  intentDigest:s.intentDigest,expiresAt:s.expiresAt});
 return Object.freeze({scope,barrierId:c.barrierId,frozenDigest:c.frozenDigest,gateDigest:c.gateDigest,callsDigest:c.callsDigest});
}
function pairOf(p:RecoveryEvidencePair){
 if(!exact(p,'outcome,terminal')||!token(p.terminal)||!token(p.outcome)||p.terminal===p.outcome)return fail();
 return Object.freeze({terminal:p.terminal,outcome:p.outcome});
}
function proofFor(c:RecoveryChallenge,p:RecoveryEvidencePair){
 return recoveryDigest(JSON.stringify(['tw-recovery-proof-v1',recoveryChallengeDigest(c),recoveryDigest(p.terminal),recoveryDigest(p.outcome)]));
}
function checked(s:State,id:WitnessIdentity):State{
 if(!uuid(id.authorityId)||!int(id.epoch,1)||!exact(s,'authorityId,clock,epoch,records,version')||
 s.version!==1||s.authorityId!==id.authorityId||s.epoch!==id.epoch||!int(s.clock)||!Array.isArray(s.records)||s.records.length>32)return fail();
 const scopes=new Set<string>(),leases=new Set<string>(),proofs=new Set<string>();
 const records=s.records.map(r=>{
  if(!exact(r,'authorizedAt,challenge,expiresAt,pair,phase,proofDigest,recordedAt,releasedAt,sealedDigest,settlementType')||
   !int(r.recordedAt)||!int(r.expiresAt,1)||r.recordedAt>=r.expiresAt||r.recordedAt>s.clock||!hash(r.proofDigest))return fail();
  const c=pinChallenge(r.challenge,id),p=pairOf(r.pair),d=hostedScopeDigest(c.scope);
  if(proofFor(c,p)!==r.proofDigest||scopes.has(d)||leases.has(c.scope.leaseId)||proofs.has(r.proofDigest))return fail();
  scopes.add(d);leases.add(c.scope.leaseId);proofs.add(r.proofDigest);
  if(r.phase==='certification-recorded'){
   if(r.sealedDigest!==null||r.settlementType!==null||r.authorizedAt!==null||r.releasedAt!==null)return fail();
  }else{
   if(!['settlement-authorized','release-acknowledged'].includes(r.phase)||!hash(r.sealedDigest)||
    !['settled','reconciled'].includes(r.settlementType??'')||!int(r.authorizedAt,r.recordedAt)||
    r.authorizedAt>=r.expiresAt||r.authorizedAt>s.clock)return fail();
   if(r.phase==='settlement-authorized'?r.releasedAt!==null:(!int(r.releasedAt,r.authorizedAt)||r.releasedAt>s.clock))return fail();
  }
  return Object.freeze({challenge:c,pair:p,proofDigest:r.proofDigest,expiresAt:r.expiresAt,recordedAt:r.recordedAt,
   phase:r.phase,sealedDigest:r.sealedDigest,settlementType:r.settlementType,authorizedAt:r.authorizedAt,releasedAt:r.releasedAt});
 });
 return Object.freeze({version:1,authorityId:id.authorityId,epoch:id.epoch,clock:s.clock,records:Object.freeze(records)});
}
export function initialHostedRecoveryEvidence(id:WitnessIdentity,now:number){
 return JSON.stringify(checked({version:1,authorityId:id.authorityId,epoch:id.epoch,clock:now,records:[]},id));
}
export function createHostedRecoveryRetention(input:WitnessIdentity,store:AdmissionPersistence,clock=Date.now){
 const id=Object.freeze({...input});
 if(!uuid(id.authorityId)||!int(id.epoch,1)||typeof store?.transaction!=='function'||typeof clock!=='function')return fail();
 async function change<T>(work:(s:State,now:number,raw:string)=>{next:State;value:T}){
  let result:{next:State;value:T}|undefined,called=false,closed=false;
  try{
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;const raw=tx.read();
    if(typeof raw!=='string'||bytes(raw)>32768)return fail();
    const s=checked(JSON.parse(raw),id),n=clock();
    if(JSON.stringify(s)!==raw||!int(n,s.clock))return fail();
    result=work(s,n,raw);const next=JSON.stringify(checked(result.next,id));
    if(bytes(next)>32768)return fail();tx.write(next);
   });
   if(!called||!result)return fail();return result.value;
  }catch{return fail();}finally{closed=true;}
 }
 function find(s:State,scope:ExecutionScope){
  const d=hostedScopeDigest(scope),r=s.records.find(r=>hostedScopeDigest(r.challenge.scope)===d);
  if(!r)return fail();return r;
 }
 return Object.freeze({
  assertCapacity(){return change((s,_,raw)=>{
   // Reserve room for two max-size tokens plus challenge/phase metadata.
   // No eviction or wraparound. Actual scalable retention is not supplied.
   if(s.records.length>=32||bytes(raw)>12000||s.records.some(r=>r.phase!=='release-acknowledged'))return fail();
   return {next:s,value:true as const};
  });},
  record(input:RecoveryChallenge,pair:RecoveryEvidencePair,proof:Proof){
   const c=pinChallenge(input,id),p=pairOf(pair),digest=proofFor(c,p),expiresAt=proof.expiresAt;
   if(!exact(proof,'expiresAt,proofDigest')||digest!==proof.proofDigest||!int(expiresAt,1))return fail();
   return change((s,n)=>{
    if(n>=expiresAt||s.records.some(r=>r.challenge.scope.leaseId===c.scope.leaseId||r.phase!=='release-acknowledged'))return fail();
    const row:Row={challenge:c,pair:p,proofDigest:digest,expiresAt,recordedAt:n,phase:'certification-recorded',
     sealedDigest:null,settlementType:null,authorizedAt:null,releasedAt:null};
    return {next:{...s,clock:n,records:[...s.records,row]},value:true as const};
   });
  },
  find(scope:ExecutionScope){const pinned=Object.freeze({...scope});return change(s=>({next:s,value:find(s,pinned)}));},
  authorizeSettlement(scope:ExecutionScope,proofDigest:string,sealedDigest:string,type:string){
   const pinned=Object.freeze({...scope});
   if(!hash(proofDigest)||!hash(sealedDigest)||type!=='settled'&&type!=='reconciled')return fail();
   return change((s,n)=>{
    const r=find(s,pinned);
    if(r.phase!=='certification-recorded'||r.proofDigest!==proofDigest||n>=r.expiresAt)return fail();
    const next:Row={...r,phase:'settlement-authorized',sealedDigest,settlementType:type,authorizedAt:n};
    return {next:{...s,clock:n,records:s.records.map(x=>x===r?next:x)},value:true as const};
   });
  },
  // Only scope retirement may call this after actual durable release ack,
  // absent matching lease, monotonic fence and exact sealed/gate checks.
  // This retained marker is historical evidence, never a release grant.
  recordRelease(scope:ExecutionScope,proofDigest:string,sealedDigest:string){
   const pinned=Object.freeze({...scope});
   if(!hash(proofDigest)||!hash(sealedDigest))return fail();
   return change((s,n)=>{
    const r=find(s,pinned);
    if(r.phase!=='settlement-authorized'||r.proofDigest!==proofDigest||r.sealedDigest!==sealedDigest)return fail();
    const next:Row={...r,phase:'release-acknowledged',releasedAt:n};
    return {next:{...s,clock:n,records:s.records.map(x=>x===r?next:x)},value:true as const};
   });
  }
 });
}
