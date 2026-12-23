// Version 2 candidate, separate from the verified v1 journal. No migration,
// automatic bootstrap, public endpoint, retry, or hosted configuration.
// All calls are trusted internal operations; the two persistence domains
// must remain independently durable. Recovery requires external quiescence.
import {randomUUID} from 'node:crypto';
import type {Head} from './admission-checkpoint.ts';
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
export type PreparedTicket=Readonly<{ticketId:string;sequence:number;head:Head}>;
export type PreparedPending=Readonly<{ticket:PreparedTicket;successor:Head|null}>;
type RecordV2=Readonly<{version:2;head:Head;sequence:number;pending:PreparedPending|null}>;
export type PreparedJournal=Readonly<{
 claim:(authorityId:string)=>Promise<PreparedTicket>;
 prepare:(ticket:PreparedTicket,next:Head)=>Promise<boolean>;
 advance:(ticket:PreparedTicket,next:Head)=>Promise<boolean>;
}>;
export type RecoveryVerifier=(pending:PreparedPending)=>Promise<Head>;
const fail=():never=>{throw Error('ADMISSION_PREPARED_JOURNAL_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const safe=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=0&&x<Number.MAX_SAFE_INTEGER;
export function checkedPreparedHead(h:Head,id:string):Head{
 if(!exact(h,'authorityId,digest,revision')||!uuid(id)||h.authorityId!==id||!safe(h.revision)||typeof h.digest!=='string'||!/^[0-9a-f]{64}$/.test(h.digest))return fail();
 return Object.freeze({...h});
}
export function samePreparedHead(a:Head,b:Head){return a.authorityId===b.authorityId&&a.revision===b.revision&&a.digest===b.digest;}
export function checkedPreparedTicket(t:PreparedTicket,id:string):PreparedTicket{
 if(!exact(t,'head,sequence,ticketId')||!uuid(t.ticketId)||!safe(t.sequence)||t.sequence<1)return fail();
 return Object.freeze({ticketId:t.ticketId,sequence:t.sequence,head:checkedPreparedHead(t.head,id)});
}
const sameTicket=(a:PreparedTicket,b:PreparedTicket)=>a.ticketId===b.ticketId&&a.sequence===b.sequence&&samePreparedHead(a.head,b.head);
function nextHead(h:Head,old:Head){
 const n=checkedPreparedHead(h,old.authorityId);
 if(n.revision!==old.revision+1)return fail();
 return n;
}
function decode(raw:unknown,id:string):RecordV2{
 if(typeof raw!=='string'||raw.length>4096)return fail();
 const r=JSON.parse(raw) as RecordV2;
 if(!exact(r,'head,pending,sequence,version')||r.version!==2||!safe(r.sequence))return fail();
 const head=checkedPreparedHead(r.head,id);
 let pending:PreparedPending|null=null;
 if(r.pending!==null){
  if(!exact(r.pending,'successor,ticket'))return fail();
  const ticket=checkedPreparedTicket(r.pending.ticket,id);
  if(ticket.sequence!==r.sequence||!samePreparedHead(ticket.head,head))return fail();
  pending=Object.freeze({ticket,successor:r.pending.successor===null?null:nextHead(r.pending.successor,head)});
 }
 return Object.freeze({version:2,head,sequence:r.sequence,pending});
}
export function initialPreparedJournal(head:Head){
 return JSON.stringify({version:2,head:checkedPreparedHead(head,head?.authorityId),sequence:0,pending:null});
}
export function createPreparedCheckpointJournal(id:string,store:AdmissionPersistence,verifyRecovery:RecoveryVerifier,makeId:()=>string=randomUUID){
 if(!uuid(id)||typeof store?.transaction!=='function'||typeof verifyRecovery!=='function'||typeof makeId!=='function')return fail();
 async function change<T>(work:(r:RecordV2)=>{value:T;next:RecordV2}):Promise<T>{
  try{
   let outcome:{value:T;next:RecordV2}|undefined,called=false,closed=false;
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    outcome=work(decode(tx.read(),id));tx.write(JSON.stringify(outcome.next));
   });
   closed=true;if(!called||!outcome)return fail();return outcome.value;
  }catch{return fail();}
 }
 const journal:PreparedJournal=Object.freeze({
  async claim(authorityId:string){
   if(authorityId!==id)return fail();
   return change(r=>{
    if(r.pending||r.sequence>=Number.MAX_SAFE_INTEGER-1)return fail();
    const ticket=checkedPreparedTicket({ticketId:makeId(),head:r.head,sequence:r.sequence+1},id);
    return {value:ticket,next:{...r,sequence:ticket.sequence,pending:{ticket,successor:null}}};
   });
  },
  async prepare(input:PreparedTicket,successor:Head){
   const t=checkedPreparedTicket(input,id),n=nextHead(successor,t.head);
   return change(r=>{
    if(!r.pending||!sameTicket(r.pending.ticket,t)||r.pending.successor!==null)return fail();
    return {value:true,next:{...r,pending:{ticket:r.pending.ticket,successor:n}}};
   });
  },
  async advance(input:PreparedTicket,successor:Head){
   const t=checkedPreparedTicket(input,id),n=nextHead(successor,t.head);
   return change(r=>{
    if(!r.pending?.successor||!sameTicket(r.pending.ticket,t)||!samePreparedHead(r.pending.successor,n))return fail();
    return {value:true,next:{...r,head:r.pending.successor,pending:null}};
   });
  }
 });
 // Operator-only. The verifier MUST independently establish that no delayed
 // writer, authority invocation or relevant operation can resume, hold the
 // recovery barrier until this procedure returns, and read the real snapshot.
 // A timeout, caller assertion, matching revision or digest alone is NOT proof.
 // Never release an individual lease here: preserve the exact recovered state.
 async function recover(){
  try{
   const pending=await change(r=>{if(!r.pending)return fail();return {value:r.pending,next:r};});
   const proven=checkedPreparedHead(await verifyRecovery(pending),id);
   const unchanged=samePreparedHead(proven,pending.ticket.head);
   if(!unchanged&&(!pending.successor||!samePreparedHead(proven,pending.successor)))return fail();
   return await change(r=>{
    if(!r.pending||!sameTicket(r.pending.ticket,pending.ticket)||JSON.stringify(r.pending.successor)!==JSON.stringify(pending.successor))return fail();
    return {value:unchanged?'unchanged' as const:'committed' as const,next:{...r,head:proven,pending:null}};
   });
  }catch{return fail();}
 }
 return Object.freeze({journal,recover});
}
