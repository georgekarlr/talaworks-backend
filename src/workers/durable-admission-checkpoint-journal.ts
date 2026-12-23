// Unregistered checkpoint journal. Storage MUST be independent of admission
// snapshot restoration, atomically persist and acknowledge before returning.
// No implicit provisioning, automatic timeout/reset, or public recovery API.
import {randomUUID} from 'node:crypto';
import type {AdmissionCheckpointJournal,Head,Ticket} from './admission-checkpoint.ts';
import type {AdmissionPersistence,AdmissionTransaction} from './distributed-admission-authority.ts';
type RecordV1=Readonly<{version:1;head:Head;pending:string|null;sequence:number}>;
type Pending=Readonly<{ticket:Ticket;sequence:number}>;
// Trusted recovery verifier must establish that the old transaction and all
// relevant executions cannot resume, independently read the admission store,
// and prove its exact unchanged checkpoint. A caller assertion is not proof.
// Committed-but-unacknowledged changes require a separate reviewed protocol.
export type UnchangedRecoveryVerifier=(pending:Pending)=>Promise<Head>;
const fail=():never=>{throw Error('ADMISSION_JOURNAL_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const safe=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=0;
function checkedHead(h:Head,id:string):Head{
 if(!exact(h,'authorityId,digest,revision')||h.authorityId!==id||!uuid(id)||!safe(h.revision)||typeof h.digest!=='string'||!/^[0-9a-f]{64}$/.test(h.digest))return fail();
 return Object.freeze({...h});
}
function same(a:Head,b:Head){return a.authorityId===b.authorityId&&a.revision===b.revision&&a.digest===b.digest;}
function decode(raw:unknown,id:string):RecordV1{
 if(typeof raw!=='string'||raw.length>2048)return fail();
 const r=JSON.parse(raw) as RecordV1;
 if(!exact(r,'head,pending,sequence,version')||r.version!==1||!(r.pending===null||uuid(r.pending))||!safe(r.sequence)||r.sequence>=Number.MAX_SAFE_INTEGER)return fail();
 return Object.freeze({version:1,head:checkedHead(r.head,id),pending:r.pending,sequence:r.sequence});
}
export function initialCheckpointJournal(head:Head){
 return JSON.stringify({version:1,head:checkedHead(head,head?.authorityId),pending:null,sequence:0});
}
export function createDurableCheckpointJournal(id:string,store:AdmissionPersistence,verifyUnchanged:UnchangedRecoveryVerifier,makeId=randomUUID){
 if(!uuid(id)||typeof store?.transaction!=='function'||typeof verifyUnchanged!=='function'||typeof makeId!=='function')return fail();
 async function change<T>(work:(r:RecordV1)=>{value:T;next:RecordV1}):Promise<T>{
  try{
   let outcome:{value:T;next:RecordV1}|undefined,called=false,closed=false;
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    const r=decode(tx.read(),id);
    outcome=work(r);
    tx.write(JSON.stringify(outcome.next));
   });
   closed=true;if(!called||!outcome)return fail();return outcome.value;
  }catch{return fail();}
 }
 const journal:AdmissionCheckpointJournal=Object.freeze({
  async claim(authorityId:string){
   if(authorityId!==id)return fail();
   return change(r=>{
    if(r.pending!==null)return fail();
    const ticketId=makeId();
    if(!uuid(ticketId)||r.sequence>=Number.MAX_SAFE_INTEGER-1)return fail();
    return {value:Object.freeze({ticketId,head:r.head}),next:{...r,pending:ticketId,sequence:r.sequence+1}};
   });
  },
  async advance(input:Ticket,value:Head){
   if(!exact(input,'head,ticketId')||!uuid(input.ticketId))return fail();
   const t=Object.freeze({ticketId:input.ticketId,head:checkedHead(input.head,id)}),next=checkedHead(value,id);
   if(next.revision!==t.head.revision+1)return fail();
   return change(r=>{
    if(r.pending!==t.ticketId||!same(r.head,t.head))return fail();
    return {value:true,next:{...r,head:next,pending:null}};
   });
  }
 });
 // Operator-only, separate from ordinary admission. No recovery by timeout,
 // no arbitrary new head, no force-clear. Even valid evidence must match the
 // original pending ticket, sequence and checkpoint in a second transaction.
 async function recoverUnchanged(){
  try{
   const pending=await change(r=>{
    if(!r.pending)return fail();
    const value=Object.freeze({ticket:Object.freeze({ticketId:r.pending,head:r.head}),sequence:r.sequence});
    return {value,next:r};
   });
   const proven=checkedHead(await verifyUnchanged(pending),id);
   if(!same(proven,pending.ticket.head))return fail();
   return await change(r=>{
    if(r.pending!==pending.ticket.ticketId||r.sequence!==pending.sequence||!same(r.head,proven))return fail();
    return {value:true,next:{...r,pending:null}};
   });
  }catch{return fail();}
 }
 return Object.freeze({journal,recoverUnchanged});
}
