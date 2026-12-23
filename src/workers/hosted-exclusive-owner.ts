// Independently durable, non-expiring exclusive owner record. No timeout
// takeover, recovery, reset or bootstrap on a request. All competing writers
// must use this owner; distinct ports alone cannot prove restore isolation.
import {randomUUID} from 'node:crypto';
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import type {WitnessIdentity} from './monotonic-recovery-witness.ts';
const fail=():never=>{throw Error('HOSTED_EXCLUSIVE_OWNER_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const int=(x:unknown,min=0):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<Number.MAX_SAFE_INTEGER;
type State=Readonly<{version:1;authorityId:string;epoch:number;generation:number;owner:string|null}>;
export type HostedOwnerTicket=Readonly<{generation:number;owner:string}>;
function identity(i:WitnessIdentity){if(!uuid(i?.authorityId)||!int(i.epoch,1))return fail();return Object.freeze({authorityId:i.authorityId,epoch:i.epoch});}
export function initialHostedOwner(input:WitnessIdentity){
 const id=identity(input);return JSON.stringify({version:1,...id,generation:0,owner:null});
}
export function createHostedExclusiveOwner(input:WitnessIdentity,store:AdmissionPersistence){
 const id=identity(input);if(typeof store?.transaction!=='function')return fail();
 function decode(raw:unknown):State{
  if(typeof raw!=='string'||raw.length>1024)return fail();
  const s=JSON.parse(raw) as State;
  if(s?.version!==1||s.authorityId!==id.authorityId||s.epoch!==id.epoch||!int(s.generation)||!(s.owner===null||uuid(s.owner)))return fail();
  const canonical={version:1 as const,...id,generation:s.generation,owner:s.owner};
  if(JSON.stringify(canonical)!==raw)return fail();return canonical;
 }
 async function change<T>(fn:(s:State)=>{next:State;value:T}){
  let result:{next:State;value:T}|undefined,called=false,closed=false;
  try{
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    result=fn(decode(tx.read()));const raw=JSON.stringify(result.next);decode(raw);tx.write(raw);
   });
   if(!called||!result)return fail();return result.value;
  }catch{return fail();}finally{closed=true;}
 }
 const matches=(s:State,t:HostedOwnerTicket)=>uuid(t?.owner)&&int(t.generation,1)&&s.owner===t.owner&&s.generation===t.generation;
 return Object.freeze({
  acquire(){
   const owner=randomUUID();
   return change(s=>{
    if(s.owner!==null||s.generation>=Number.MAX_SAFE_INTEGER-2)return fail();
    const generation=s.generation+1;
    return {next:{...s,generation,owner},value:Object.freeze({generation,owner})};
   });
  },
  assert(ticket:HostedOwnerTicket){return change(s=>{if(!matches(s,ticket))return fail();return {next:s,value:true as const};});},
  // Only the exclusive composition calls this after all callback work and
  // anchored persistence have completed. Not an operator override API.
  release(ticket:HostedOwnerTicket){return change(s=>{if(!matches(s,ticket))return fail();return {next:{...s,owner:null},value:true as const};});}
 });
}
