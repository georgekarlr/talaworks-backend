// Dedicated, pre-provisioned transaction record for one execution scope.
// Durable claims are spent before dispatch. No reset, reopening or retry.
// This gate does not itself serialize changes in external authority stores.
import {createHash,randomUUID} from 'node:crypto';
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import type {ExecutionScope} from './execution-recovery-ledger.ts';
import type {HostedDispatchCall} from './hosted-execution-broker.ts';
import {hostedStorageAdmission} from './storage-routes.ts';
const fail=():never=>{throw Error('HOSTED_DISPATCH_GATE_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const int=(x:unknown,min=0,max=Number.MAX_SAFE_INTEGER-1):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const exact=(x:unknown,keys:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===keys;
export function hostedScopeDigest(s:ExecutionScope){
 if(!exact(s,'authorityId,epoch,expiresAt,fence,intentDigest,kind,leaseId,manifestDigest,method,path,principalId,sessionId')||
 !uuid(s.authorityId)||!uuid(s.leaseId)||!uuid(s.principalId)||!uuid(s.sessionId)||!int(s.epoch,1)||!int(s.fence,1)||!int(s.expiresAt,1)||
 !hash(s.intentDigest)||!hash(s.manifestDigest))return fail();
 if(s.kind==='cleanup'){if(s.method!==null||s.path!==null)return fail();}
 else if(typeof s.path!=='string'||typeof s.method!=='string'||hostedStorageAdmission(s.path,s.method)!==s.kind)return fail();
 return createHash('sha256').update(JSON.stringify(Object.keys(s).sort().map(k=>[k,s[k as keyof ExecutionScope]]))).digest('hex');
}
type Claim=Readonly<{sequence:number;revision:number;intentDigest:string}>;
type State=Readonly<{version:1;scopeDigest:string;clock:number;last:Claim|null;barrierId:string|null}>;
function decode(raw:unknown,id:string):State{
 if(typeof raw!=='string'||raw.length>2048)return fail();
 const s=JSON.parse(raw) as State;
 if(!exact(s,'barrierId,clock,last,scopeDigest,version')||s.version!==1||s.scopeDigest!==id||!int(s.clock)||
 !(s.barrierId===null||uuid(s.barrierId)))return fail();
 const l=s.last;
 if(l!==null&&(!exact(l,'intentDigest,revision,sequence')||!int(l.sequence,1,64)||!int(l.revision,1)||!hash(l.intentDigest)))return fail();
 const canonical={version:1 as const,scopeDigest:id,clock:s.clock,last:l===null?null:{sequence:l.sequence,revision:l.revision,intentDigest:l.intentDigest},barrierId:s.barrierId};
 if(JSON.stringify(canonical)!==raw)return fail();return canonical;
}
// Explicit provisioning helper; no automatic creation on missing storage.
export function initialHostedDispatchGate(scope:ExecutionScope,now:number){
 if(!int(now))return fail();
 return JSON.stringify({version:1,scopeDigest:hostedScopeDigest(scope),clock:now,last:null,barrierId:null});
}
export function createHostedDispatchGate(scope:ExecutionScope,store:AdmissionPersistence,clock=Date.now){
 const id=hostedScopeDigest(scope),expiresAt=scope.expiresAt;
 if(typeof store?.transaction!=='function'||typeof clock!=='function')return fail();
 async function change<T>(fn:(s:State,now:number)=>{next:State;value:T}){
  let result:{next:State;value:T}|undefined,called=false,closed=false;
  try{
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    const s=decode(tx.read(),id),now=clock();if(!int(now,s.clock))return fail();
    result=fn(s,now);const raw=JSON.stringify(result.next);decode(raw,id);tx.write(raw);
   });
   if(!called||!result)return fail();return result.value;
  }catch{return fail();}finally{closed=true;}
 }
 return Object.freeze({
  claim(call:HostedDispatchCall){
   if(!exact(call,'intentDigest,revision,scope,sequence')||hostedScopeDigest(call.scope)!==id||
    !int(call.sequence,1,64)||!int(call.revision,1)||!hash(call.intentDigest))return fail();
   const claim=Object.freeze({sequence:call.sequence,revision:call.revision,intentDigest:call.intentDigest});
   return change((s,now)=>{
    if(s.barrierId||now>=expiresAt||claim.sequence!==(s.last?.sequence??0)+1||
       s.last&&claim.revision<=s.last.revision)return fail();
    return {next:{...s,clock:now,last:claim},value:claim};
   });
  },
  close(){
   const barrierId=randomUUID();
   return change((s,now)=>{
    if(s.barrierId)return fail();
    return {next:{...s,clock:now,barrierId},value:barrierId};
   });
  },
  inspect(){return change(s=>({next:s,value:Object.freeze({...s,last:s.last&&Object.freeze({...s.last})})}));}
 });
}

export function readHostedDispatchGateSnapshot(raw:unknown,scope:ExecutionScope){
 const state=decode(raw,hostedScopeDigest(scope));
 return Object.freeze({...state,last:state.last&&Object.freeze({...state.last})});
}
