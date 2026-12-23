// Unregistered pure candidate. A trusted authority MUST atomically persist
// state before acknowledgment; settlement inputs require independent proof.
export type AdmissionPolicy=Readonly<{storageLimit:number;cleanupLimit:number;leaseMs:number}>;
export type AdmissionKind='read'|'write'|'cleanup';
type Phase='reserved'|'active'|'quarantined';
type Scope=Readonly<{principalId:string;sessionId:string;kind:AdmissionKind}>;
export type AdmissionLease=Readonly<Scope&{leaseId:string;fence:number;expiresAt:number;phase:Phase}>;
export type AdmissionState=Readonly<{version:1;policy:AdmissionPolicy;clock:number;nextFence:number;leases:readonly AdmissionLease[]}>;
type Ref=Scope&{leaseId:string;fence:number};
export type AdmissionCommand={type:'inspect'}|({type:'acquire';leaseId:string}&Scope)|({type:'begin'|'renew'|'uncertain'|'release_unused'|'settled'|'reconciled'}&Ref);
type Code='granted'|'begun'|'renewed'|'quarantined'|'released'|'absent'|'denied'|'conflict'|'invalid_phase'|'inspected';
const fail=():never=>{throw Error('ADMISSION_STATE_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const int=(x:unknown,min:number,max=Number.MAX_SAFE_INTEGER):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const kind=(x:unknown):x is AdmissionKind=>x==='read'||x==='write'||x==='cleanup';
const lane=(k:AdmissionKind)=>k==='cleanup'?'cleanup':'storage';
const scope=(x:Scope)=>uuid(x?.principalId)&&uuid(x?.sessionId)&&kind(x?.kind);
const exact=(x:unknown,keys:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===keys;
function policy(p:AdmissionPolicy){
 // State size ceilings only; NOT recommended deployment budgets.
 if(!exact(p,'cleanupLimit,leaseMs,storageLimit')||!int(p.storageLimit,1,32)||!int(p.cleanupLimit,1,8)||!int(p.leaseMs,1000,300000))return fail();
 return Object.freeze({storageLimit:p.storageLimit,cleanupLimit:p.cleanupLimit,leaseMs:p.leaseMs});
}
function snapshot(p:AdmissionPolicy,clock:number,nextFence:number,leases:readonly AdmissionLease[]):AdmissionState{
 return Object.freeze({version:1,policy:p,clock,nextFence,leases:Object.freeze(leases.map(l=>Object.freeze({...l})))});
}
export function newAdmissionState(p:AdmissionPolicy,now:number){
 if(!int(now,0,Number.MAX_SAFE_INTEGER-300000))return fail();
 return snapshot(policy(p),now,1,[]);
}
function checked(s:AdmissionState,now:number){
 if(!exact(s,'clock,leases,nextFence,policy,version')||s.version!==1||!int(s.clock,0)||!int(now,s.clock,Number.MAX_SAFE_INTEGER-300000)||!int(s.nextFence,1)||!Array.isArray(s.leases))return fail();
 const p=policy(s.policy);
 if(s.leases.length>p.storageLimit+p.cleanupLimit)return fail();
 const ids=new Set<string>(),fences=new Set<number>(),actors=new Set<string>();let storage=0,cleanup=0;
 for(const l of s.leases){
  if(!exact(l,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId')||!scope(l)||!uuid(l.leaseId)||!int(l.fence,1,s.nextFence-1)||!int(l.expiresAt,1)||!['reserved','active','quarantined'].includes(l.phase)||ids.has(l.leaseId)||fences.has(l.fence)||actors.has(lane(l.kind)+':'+l.principalId))return fail();
  ids.add(l.leaseId);fences.add(l.fence);actors.add(lane(l.kind)+':'+l.principalId);
  if(l.kind==='cleanup')cleanup++;else storage++;
 }
 if(storage>p.storageLimit||cleanup>p.cleanupLimit)return fail();
 return {p,leases:s.leases.map(l=>l.expiresAt<=now?{...l,phase:'quarantined' as const}:l)};
}
export function transitionAdmission(s:AdmissionState,c:AdmissionCommand,now:number){
 const {p,leases}=checked(s,now);let next=s.nextFence;
 const result=(code:Code,rows:readonly AdmissionLease[]=leases,l?:AdmissionLease)=>Object.freeze({state:snapshot(p,now,next,rows),code,lease:l?Object.freeze({...l}):undefined});
 if(c?.type==='inspect'){if(!exact(c,'type'))return fail();return result('inspected');}
 if(!c||!scope(c)||!uuid(c.leaseId))return fail();
 if(c.type==='acquire'){
  if(!exact(c,'kind,leaseId,principalId,sessionId,type'))return fail();
  // No second usable grant after a lost acknowledgement.
  if(leases.some(l=>l.leaseId===c.leaseId))return result('conflict');
  const same=leases.filter(l=>lane(l.kind)===lane(c.kind));
  if(same.length>=(c.kind==='cleanup'?p.cleanupLimit:p.storageLimit)||same.some(l=>l.principalId===c.principalId))return result('denied');
  if(next===Number.MAX_SAFE_INTEGER)return fail();
  const l:AdmissionLease={leaseId:c.leaseId,fence:next++,principalId:c.principalId,sessionId:c.sessionId,kind:c.kind,phase:'reserved',expiresAt:now+p.leaseMs};
  return result('granted',[...leases,l],l);
 }
 if(!exact(c,'fence,kind,leaseId,principalId,sessionId,type')||!int(c.fence,1)||!['begin','renew','uncertain','release_unused','settled','reconciled'].includes(c.type))return fail();
 const l=leases.find(l=>l.leaseId===c.leaseId);
 if(!l)return result('absent');
 if(l.fence!==c.fence||l.principalId!==c.principalId||l.sessionId!==c.sessionId||l.kind!==c.kind)return result('conflict');
 const update=(code:Code,patch:Partial<AdmissionLease>)=>{const n={...l,...patch};return result(code,leases.map(row=>row===l?n:row),n);};
 const release=()=>result('released',leases.filter(row=>row!==l));
 switch(c.type){
  case 'begin':return l.phase==='reserved'?update('begun',{phase:'active'}):result('invalid_phase');
  case 'renew':return l.phase==='active'?update('renewed',{expiresAt:now+p.leaseMs}):result('invalid_phase');
  case 'uncertain':return update('quarantined',{phase:'quarantined'});
  case 'release_unused':return l.phase==='reserved'?release():result('invalid_phase');
  // Never expose these as caller-asserted settlement endpoints.
  case 'settled':return l.phase==='active'?release():result('invalid_phase');
  case 'reconciled':return l.phase==='quarantined'?release():result('invalid_phase');
  default:return fail();
 }
}
