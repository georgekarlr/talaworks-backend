// Independent checkpoint protocol, unregistered. A production journal must
// atomically claim a single pending ticket and advance only its exact head,
// survive independently of the admission database, and NEVER expire/reset
// pending tickets automatically. No concrete hosted journal is supplied.
import {createHash} from 'node:crypto';
import type {AdmissionPersistence,AdmissionTransaction} from './distributed-admission-authority.ts';
export type Head=Readonly<{authorityId:string;revision:number;digest:string}>;
export type Ticket=Readonly<{ticketId:string;head:Head}>;
export type AdmissionCheckpointJournal={
 claim:(authorityId:string)=>Promise<Ticket>;
 advance:(ticket:Ticket,next:Head)=>Promise<boolean>;
};
const fail=():never=>{throw Error('ADMISSION_CHECKPOINT_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const digest=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const exact=(x:unknown,keys:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===keys;
export function admissionCheckpoint(raw:unknown,authorityId:string):Head{
 if(!uuid(authorityId)||typeof raw!=='string'||raw.length>32768||new TextEncoder().encode(raw).length>32768)return fail();
 const value=JSON.parse(raw);
 if(!exact(value,'authorityId,revision,state,version')||value.version!==1||value.authorityId!==authorityId||!Number.isSafeInteger(value.revision)||value.revision<0)return fail();
 return Object.freeze({authorityId,revision:value.revision,digest:createHash('sha256').update(raw,'utf8').digest('hex')});
}
function checkedTicket(t:Ticket,authorityId:string):Ticket{
 if(!exact(t,'head,ticketId')||!uuid(t.ticketId)||!exact(t.head,'authorityId,digest,revision')||t.head.authorityId!==authorityId||!Number.isSafeInteger(t.head.revision)||t.head.revision<0||!digest(t.head.digest))return fail();
 return Object.freeze({ticketId:t.ticketId,head:Object.freeze({...t.head})});
}
export function checkpointedAdmissionPersistence(authorityId:string,store:AdmissionPersistence,journal:AdmissionCheckpointJournal):AdmissionPersistence{
 if(!uuid(authorityId)||typeof store?.transaction!=='function'||typeof journal?.claim!=='function'||typeof journal?.advance!=='function')return fail();
 return Object.freeze({async transaction(work:(tx:AdmissionTransaction)=>void){
  try{
   const ticket=checkedTicket(await journal.claim(authorityId),authorityId);
   let next:Head|undefined,invoked=false,closed=false;
   await store.transaction(tx=>{
    if(invoked||closed)return fail();invoked=true;
    let read=false,open=true;
    const wrapped:AdmissionTransaction=Object.freeze({
     read(){
      if(!open||read||next)return fail();read=true;
      const raw=tx.read(),actual=admissionCheckpoint(raw,authorityId);
      if(actual.revision!==ticket.head.revision||actual.digest!==ticket.head.digest)return fail();
      return raw;
     },
     write(raw:string){
      if(!open||!read||next)return fail();
      const h=admissionCheckpoint(raw,authorityId);
      if(h.revision!==ticket.head.revision+1)return fail();
      tx.write(raw);next=h;
     }
    });
    try{if(work(wrapped)!==undefined||!read||!next)return fail();}finally{open=false;}
   });
   closed=true;
   if(!invoked||!next||await journal.advance(ticket,next)!==true)return fail();
   // Only now may the outer authority acknowledge a grant.
  }catch{return fail();}
  // Never release a pending ticket on failure. A lost commit/advance may
  // have succeeded. Recovery requires an independently reviewed procedure
  // proving current state and cessation; no automatic repair or retry.
 }});
}
