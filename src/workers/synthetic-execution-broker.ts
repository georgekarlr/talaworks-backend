// Unregistered single-owner prototype for SYNTHETIC effects only.
// No network dispatch, production credentials, reusable grant or release.
// All calls and freezes for this scope must enter this instance. The local
// close latch is not distributed fencing; external authority/witness changes
// and remote dispatch/cessation remain separate unsolved acceptance gates.
import type {createExecutionAuthorization} from './execution-authorization.ts';
import type {createExecutionLedger,ExecutionScope} from './execution-recovery-ledger.ts';
type Authorization=ReturnType<typeof createExecutionAuthorization>;
type Ledger=Pick<ReturnType<typeof createExecutionLedger>,'apply'|'certify'>;
type Effect=(input:Readonly<{sequence:number;intentDigest:string}>)=>Promise<string>;
const fail=():never=>{throw Error('SYNTHETIC_BROKER_UNAVAILABLE');};
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
export async function createSyntheticExecutionBroker(scope:ExecutionScope,authorization:Authorization,ledger:Ledger,clock:()=>number,effect:Effect){
 if(typeof authorization?.register!=='function'||typeof authorization?.start!=='function'||typeof ledger?.apply!=='function'||typeof ledger?.certify!=='function'||typeof clock!=='function'||typeof effect!=='function')return fail();
 const ref=Object.freeze({...scope});
 const fresh=()=>{const n=clock();if(!Number.isSafeInteger(n)||n<0||n>=ref.expiresAt)return fail();};
 // Explicit fresh registration, never resume a persisted operation in a new
 // owner. Lost register acknowledgment leaves the scope unavailable.
 try{fresh();await authorization.register(ref);fresh();}catch{return fail();}
 let closed=false,running=false,freezeAttempted=false,frozenId:string|undefined,sequence=1;
 let entry:Promise<{completion:Promise<string>}>|undefined;
 async function exercise(intentDigest:string){
  if(closed||running||!hash(intentDigest)||sequence>64)return fail();
  running=true;
  const n=sequence,call=Object.freeze({sequence:n,intentDigest});
  try{
   // Publish the entry promise before any trusted callbacks execute. Freeze
   // synchronously closes the gate, then waits for this entry only (not the
   // effect result). It cannot be overtaken by a queued initiation.
   entry=Promise.resolve().then(async()=>{
    if(closed)return fail();
    fresh();
    await authorization.start(ref,n,intentDigest);
    // No await or externally callable code between this final local gate
    // and invoking the synthetic callback. A callback that defers real
    // network dispatch would NOT be covered by this property.
    fresh();if(closed)return fail();
    let completion:Promise<string>;
    try{completion=Promise.resolve(effect(call));}catch(e){completion=Promise.reject(e);}
    void completion.catch(()=>{});
    return {completion};
   });
   const {completion}=await entry;
   let observed:string|null=null;
   try{const result=await completion;if(hash(result))observed=result;}catch{}
   // Observe exactly once; never retry a lost observation acknowledgment.
   // Late observation while frozen is recorded and invalidates staged proof.
   await ledger.apply({type:'observe',scope:ref,sequence:n,intentDigest,outcome:observed===null?'unknown':'acknowledged',resultDigest:observed});
   if(observed===null||closed)return fail();
   fresh();sequence++;
   return Object.freeze({code:'synthetic-observed' as const,sequence:n});
  }catch{closed=true;return fail();}
  finally{running=false;entry=undefined;}
 }
 async function freeze(barrierId:string){
  if(!uuid(barrierId)||freezeAttempted)return fail();
  // Close before the first await. Even a failed durable freeze leaves this
  // owner closed, and the fresh registration rule disallows owner replay.
  closed=true;freezeAttempted=true;
  const pending=entry;
  if(pending)try{await pending;}catch{}
  try{
   await ledger.apply({type:'freeze',scope:ref,barrierId});
   frozenId=barrierId;return Object.freeze({code:'frozen' as const});
  }catch{return fail();}
 }
 async function certify(barrierId:string){
  // Local inactivity is necessary, NOT sufficient; the independent ledger
  // verifier still decides. Never release admission or reopen the gate.
  if(!closed||running||frozenId!==barrierId)return fail();
  try{await ledger.certify(barrierId);return Object.freeze({code:'certified-frozen' as const});}catch{return fail();}
 }
 return Object.freeze({exercise,freeze,certify});
}
