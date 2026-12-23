// Unmounted current-head review consumer. No issuer, live endpoint, acceptance or persistence.
import {createHash,createPublicKey,randomUUID,verify} from 'node:crypto';
import {storageId} from './user-storage-repository-scope.ts';
import {verifyWriterCollectorCheckpoint,planAnchoredWriterCompletionIngestion,type WriterCheckpointHead,type WriterCheckpointRoot} from './workflow-writer-collector-checkpoint.ts';
import {prepareWriterCompletionTrust,type WriterCompletionTrust} from './workflow-writer-completion-trust.ts';
import type {WriterAdmissionContext} from './workflow-writer-completion-evidence.ts';
import type {WriterInventoryScope} from './workflow-writer-drain-inventory.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_CURRENT_HEAD_UNVERIFIED');};
const epoch=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
const domain='talaworks-writer-current-head-v1\n';
const purpose='writer-completion-review' as const;
const reviewBudgetMs=5000;
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export type WriterCurrentHeadChallenge=Readonly<Pick<WriterInventoryScope,'organizationId'|'destinationId'|'bindingMode'|'bindingFingerprint'>&{
 version:1;purpose:typeof purpose;authorityId:string;rootId:string;challengeId:string;requestedAt:number;deadlineAt:number;
}>;
export type WriterCurrentHeadAuthority=Readonly<{
 authorityId:string;publicKeyDer:Uint8Array;
 // Must independently read the current accepted head; no expected head is sent.
 requestHead:(challenge:WriterCurrentHeadChallenge,signal:AbortSignal)=>Promise<unknown>;
}>;
export type WriterCurrentHeadReviewConfig=Readonly<{
 scope:WriterInventoryScope;trust:WriterCompletionTrust;checkpointEnvelope:unknown;
 expectedHead:WriterCheckpointHead;root:WriterCheckpointRoot;authority:WriterCurrentHeadAuthority;signal:AbortSignal;
}>;
async function bounded<T>(signal:AbortSignal,work:()=>Promise<T>):Promise<T>{
 if(signal.aborted)return fail();
 let listener:()=>void=()=>{};
 const cancelled=new Promise<never>((_,reject)=>{listener=()=>reject(Error('WORKFLOW_WRITER_CURRENT_HEAD_UNVERIFIED'));signal.addEventListener('abort',listener,{once:true});});
 try{
  const result=await Promise.race([cancelled,Promise.resolve().then(()=>{if(signal.aborted)return fail();return work();})]);
  if(signal.aborted)return fail();return result;
 }finally{signal.removeEventListener('abort',listener);}
}
// One request owns both reads and the intervening synchronous receipt review.
// The independent pin, accepted checkpoint and request callback are trusted
// composition inputs, not browser/receipt inputs. No lease or transaction lock.
export async function reviewCurrentWriterCompletionIngestion(config:WriterCurrentHeadReviewConfig,input:Readonly<{
 rawInventory:unknown;admission:WriterAdmissionContext;rawStored:unknown;rawIncoming:unknown;
}>){
 try{
  if(!config||!(config.signal instanceof AbortSignal)||config.signal.aborted)return fail();
  const startedAt=Date.now(),startedMono=performance.now(),deadlineAt=startedAt+reviewBudgetMs;
  const signal=AbortSignal.any([config.signal,AbortSignal.timeout(reviewBudgetMs)]);
  const scope=Object.freeze({...config.scope});
  const root=Object.freeze({rootId:config.root.rootId,publicKeyDer:Buffer.from(config.root.publicKeyDer)});
  const anchor=verifyWriterCollectorCheckpoint(scope,config.trust,config.checkpointEnvelope,config.expectedHead,root,startedAt);
  const snapshot=prepareWriterCompletionTrust(config.trust,scope,anchor.head.acceptedAt);
  if(snapshot.digest!==anchor.head.digest||snapshot.revision!==anchor.head.revision)return fail();
  // Snapshot immutable key material before the first await. Do not reuse mutable config.
  const trust:WriterCompletionTrust={requiredRevision:snapshot.revision,registry:{revision:snapshot.revision,organizationId:scope.organizationId,
   destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint,
   keys:snapshot.snapshot.keys.map(k=>({collectorId:k.collectorId,publicKeyDer:Buffer.from(k.publicKeyHex,'hex'),notBefore:k.notBefore,notAfter:k.notAfter,state:k.state}))}};
  const authority=config.authority;
  if(!authority||!storageId(authority.authorityId)||authority.authorityId===root.rootId||
   !(authority.publicKeyDer instanceof Uint8Array)||authority.publicKeyDer.byteLength!==44||typeof authority.requestHead!=='function')return fail();
  const authorityId=authority.authorityId,requestHead=authority.requestHead,der=Buffer.from(authority.publicKeyDer);
  const key=createPublicKey({key:der,format:'der',type:'spki'}),hex=der.toString('hex');
  if(key.asymmetricKeyType!=='ed25519'||!Buffer.from(key.export({format:'der',type:'spki'})).equals(der)||der.equals(root.publicKeyDer)||
   snapshot.snapshot.keys.some(k=>k.collectorId===authorityId||k.publicKeyHex===hex))return fail();
  function live(){
   const now=Date.now();if(signal.aborted||!epoch(now)||now<startedAt||now>=deadlineAt||performance.now()-startedMono>=reviewBudgetMs)return fail();return now;
  }
  async function read(){
   const challenge:WriterCurrentHeadChallenge=Object.freeze({version:1,purpose,authorityId,rootId:root.rootId,challengeId:randomUUID(),requestedAt:live(),deadlineAt,
    organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint});
   const raw=await bounded(signal,()=>requestHead(challenge,signal)),now=live();
   const e=exact(raw,'payload,signature');
   if(typeof e.payload!=='string'||Buffer.byteLength(e.payload,'utf8')>2048||typeof e.signature!=='string'||!/^[A-Za-z0-9_-]{86}$/.test(e.signature))return fail();
   const signature=Buffer.from(e.signature,'base64url');
   if(signature.length!==64||signature.toString('base64url')!==e.signature||!verify(null,Buffer.from(domain+e.payload,'utf8'),key,signature))return fail();
   const p=exact(JSON.parse(e.payload),'acceptedAt,authorityId,bindingFingerprint,bindingMode,challengeId,deadlineAt,destinationId,digest,expiresAt,observedAt,organizationId,previousDigest,purpose,requestedAt,revision,rootId,version');
   if(JSON.stringify(Object.fromEntries(Object.keys(p).sort().map(k=>[k,p[k]])))!==e.payload||
    Object.keys(challenge).some(k=>p[k]!==challenge[k as keyof WriterCurrentHeadChallenge])||
    p.revision!==anchor.head.revision||p.digest!==anchor.head.digest||p.acceptedAt!==anchor.head.acceptedAt||p.previousDigest!==anchor.head.previousDigest||
    !epoch(p.observedAt)||p.observedAt<challenge.requestedAt||p.observedAt>now||p.observedAt<anchor.head.acceptedAt||
    !epoch(p.expiresAt)||p.expiresAt<=now||p.expiresAt>deadlineAt)return fail();
   return Object.freeze({challengeId:challenge.challengeId,observedAt:p.observedAt,expiresAt:p.expiresAt,
    proofDigest:createHash('sha256').update(domain+e.payload+'\n'+e.signature,'utf8').digest('hex')});
  }
  const first=await read();
  const result=planAnchoredWriterCompletionIngestion(input.rawInventory,scope,input.admission,input.rawStored,input.rawIncoming,trust,
   {payload:anchor.payload,signature:anchor.signature},anchor.head,root);
  const second=await read(),now=live();
  if(first.challengeId===second.challengeId||second.observedAt<first.observedAt||first.expiresAt<=now||second.expiresAt<=now)return fail();
  // Both observations only describe point-in-time asserted head state. A later
  // head can change immediately; future acceptance must serialize independently.
  return Object.freeze({status:'review-only' as const,anchor:result.anchor,plan:result.plan,observations:Object.freeze([first,second]),
   physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
 }catch{return fail();}
}
