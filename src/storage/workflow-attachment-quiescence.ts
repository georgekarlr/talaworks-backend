// Verification boundary for an independently trusted quiescence authority.
// This module never asserts quiescence from elapsed time, a local counter,
// a missing provider listing, or caller-supplied data. No default issuer.
import {createHash,createPublicKey,randomUUID,verify as verifySignature} from 'node:crypto';
import type {VerifiedActor} from './transfer-repository.ts';
import type {parseWorkflowRemovalTarget} from './workflow-attachment-terminal-removal.ts';
import {storageId} from './user-storage-repository-scope.ts';
type Target=ReturnType<typeof parseWorkflowRemovalTarget>;
type Challenge=Readonly<{version:1;issuerId:string;challengeId:string;targetDigest:string;actorId:string;sessionId:string;requiredUntil:number;target:Target}>;
export type WorkflowQuiescenceAuthority=Readonly<{
 issuerId:string;
 // Pinned Ed25519 SPKI DER bytes, supplied by trusted deployment config.
 publicKeyDer:Uint8Array;
 requestAttestation:(challenge:Challenge,signal:AbortSignal)=>Promise<unknown>;
}>;
const fail=():never=>{throw Error('WORKFLOW_QUIESCENCE_UNVERIFIED');};
const sha=(v:string)=>createHash('sha256').update(v,'utf8').digest('hex');
const domain='talaworks-workflow-quiescence-v1\n';
// An injected transport or actor verifier may ignore its AbortSignal. Bound
// the wait independently; discard late results, never infer quiescence.
async function withinDeadline<T>(signal:AbortSignal,work:()=>Promise<T>):Promise<T>{
 if(signal.aborted)return fail();
 let rejectAbort=()=>{};
 const abort=new Promise<never>((_,reject)=>{rejectAbort=()=>reject(Error('WORKFLOW_QUIESCENCE_UNVERIFIED'));});
 signal.addEventListener('abort',rejectAbort,{once:true});
 try{
  if(signal.aborted)return fail();
  const result=await Promise.race([Promise.resolve().then(()=>{if(signal.aborted)return fail();return work();}),abort]);
  if(signal.aborted)return fail();
  return result;
 }finally{signal.removeEventListener('abort',rejectAbort);}
}
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export function createWorkflowQuiescenceVerifier(authority:WorkflowQuiescenceAuthority,actor:VerifiedActor,verifyActor:()=>Promise<VerifiedActor>){
 if(!authority||!storageId(authority.issuerId)||!(authority.publicKeyDer instanceof Uint8Array)||authority.publicKeyDer.byteLength!==44||
 typeof authority.requestAttestation!=='function'||!storageId(actor.principalId)||!storageId(actor.sessionId))return fail();
 const pinned=createPublicKey({key:Buffer.from(authority.publicKeyDer),format:'der',type:'spki'});
 if(pinned.asymmetricKeyType!=='ed25519')return fail();
 const issuerId=authority.issuerId,request=authority.requestAttestation,principalId=actor.principalId,sessionId=actor.sessionId;
 let targetDigest:string|undefined,fenceId:string|undefined,busy=false,failed=false,checks=0;
 async function live(signal:AbortSignal){
  const a=await withinDeadline(signal,verifyActor);
  if(signal.aborted||a.principalId!==principalId||a.sessionId!==sessionId)return fail();
 }
 return async(rawTarget:Target,signal:AbortSignal):Promise<string>=>{
  if(busy||failed||++checks>5||signal.aborted)return fail();
  const target=Object.freeze({...rawTarget});
  const started=Date.now(),remaining=target.expiresAt-started;
  if(!Number.isSafeInteger(target.expiresAt)||remaining<=0)return fail();
  const deadline=AbortSignal.any([signal,AbortSignal.timeout(Math.min(5000,remaining))]);
  busy=true;
  try{
   await live(deadline);
   const digest=sha(JSON.stringify(['tw-workflow-removal-target-v1',target.jobId,target.attemptId,target.reservationId,target.destinationId,target.mode,target.fingerprint,target.objectId,target.generation,target.kind,target.sha256,target.expiresAt]));
   if(targetDigest!==undefined&&targetDigest!==digest)return fail();targetDigest=digest;
   // The authority must attest a durable exclusive writer fence (not a
   // lease that can expire mid-request), all previously admitted provider
   // writes positively drained, and no out-of-band writer to this scope.
   const challenge:Challenge=Object.freeze({version:1,issuerId,challengeId:randomUUID(),targetDigest:digest,actorId:principalId,sessionId,requiredUntil:target.expiresAt,target:Object.freeze({...target})});
   const raw=exact(await withinDeadline(deadline,()=>request(challenge,deadline)),'payload,signature');
   if(deadline.aborted||typeof raw.payload!=='string'||Buffer.byteLength(raw.payload,'utf8')>4096||
    typeof raw.signature!=='string'||!/^[A-Za-z0-9_-]{86}$/.test(raw.signature))return fail();
   const sig=Buffer.from(raw.signature,'base64url');
   if(sig.length!==64||sig.toString('base64url')!==raw.signature||!verifySignature(null,Buffer.from(domain+raw.payload,'utf8'),pinned,sig))return fail();
   const p=exact(JSON.parse(raw.payload),'actorId,challengeId,expiresAt,fenceId,fencedThrough,issuedAt,issuerId,noExternalWriters,priorWritesDrained,sessionId,targetDigest,version,writerFenceDurable');
   const now=Date.now();
   if(p.version!==1||p.issuerId!==issuerId||p.challengeId!==challenge.challengeId||p.targetDigest!==digest||p.actorId!==principalId||p.sessionId!==sessionId||
    !storageId(p.fenceId)||fenceId!==undefined&&p.fenceId!==fenceId||p.writerFenceDurable!==true||p.priorWritesDrained!==true||p.noExternalWriters!==true||
    typeof p.issuedAt!=='number'||!Number.isSafeInteger(p.issuedAt)||p.issuedAt<started-5000||p.issuedAt>now+5000||
    typeof p.expiresAt!=='number'||!Number.isSafeInteger(p.expiresAt)||p.expiresAt<=now||p.expiresAt>p.issuedAt+30000||
    typeof p.fencedThrough!=='number'||!Number.isSafeInteger(p.fencedThrough)||p.fencedThrough<target.expiresAt||now>=target.expiresAt)return fail();
   await live(deadline);if(deadline.aborted||Date.now()>=p.expiresAt||Date.now()>=target.expiresAt)return fail();
   fenceId=p.fenceId;
   // Bind the authenticated positive proof to removal evidence without
   // exposing its payload or provider identity in the HTTP response.
   return sha(domain+raw.payload+'\n'+raw.signature);
  }catch(e){failed=true;throw e;}finally{busy=false;}
 };
}
