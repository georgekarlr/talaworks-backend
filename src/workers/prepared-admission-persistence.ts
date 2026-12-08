// Compute exactly once, durably prepare successor, compare-and-commit,
// advance. Unregistered candidate; no external I/O in database callbacks.
// The port's first transaction writes the identical old snapshot because
// the current synchronous port requires one read and one write. No logical
// admission transition is committed before prepare succeeds.
import {admissionCheckpoint} from './admission-checkpoint.ts';
import {checkedPreparedTicket,samePreparedHead,type PreparedJournal} from './prepared-admission-journal.ts';
import type {AdmissionPersistence,AdmissionTransaction} from './distributed-admission-authority.ts';
const fail=():never=>{throw Error('ADMISSION_PREPARED_CHECKPOINT_UNAVAILABLE');};
export function preparedAdmissionPersistence(authorityId:string,store:AdmissionPersistence,journal:PreparedJournal):AdmissionPersistence{
 if(typeof store?.transaction!=='function'||typeof journal?.claim!=='function'||typeof journal?.prepare!=='function'||typeof journal?.advance!=='function')return fail();
 return Object.freeze({async transaction(work:(tx:AdmissionTransaction)=>void){
  try{
   const ticket=checkedPreparedTicket(await journal.claim(authorityId),authorityId);
   let proposal:string|undefined,old:string|undefined,called=false,closed=false;
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    const raw=tx.read();
    if(typeof raw!=='string'||!samePreparedHead(admissionCheckpoint(raw,authorityId),ticket.head))return fail();
    old=raw;
    let read=false,open=true;
    const staged:AdmissionTransaction=Object.freeze({
     read(){if(!open||read||proposal!==undefined)return fail();read=true;return raw;},
     write(value:string){
      if(!open||!read||proposal!==undefined)return fail();
      const next=admissionCheckpoint(value,authorityId);
      if(next.revision!==ticket.head.revision+1)return fail();
      proposal=value;
     }
    });
    try{if(work(staged)!==undefined||!read||proposal===undefined)return fail();}finally{open=false;}
    tx.write(raw);
   });
   closed=true;
   if(!called||old===undefined||proposal===undefined)return fail();
   const next=admissionCheckpoint(proposal,authorityId),expected=old,proposed=proposal;
   if(await journal.prepare(ticket,next)!==true)return fail();
   let committedCallback=false,commitClosed=false;
   await store.transaction(tx=>{
    if(committedCallback||commitClosed)return fail();committedCallback=true;
    const current=tx.read();
    if(current!==expected||!samePreparedHead(admissionCheckpoint(current,authorityId),ticket.head))return fail();
    tx.write(proposed);
   });
   commitClosed=true;
   if(!committedCallback||await journal.advance(ticket,next)!==true)return fail();
  }catch{return fail();}
  // Any interruption retains the pending ticket or committed head. Do not
  // invoke work again, retry a write, or clear a pending ticket automatically.
 }});
}
