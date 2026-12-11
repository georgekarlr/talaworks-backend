// Candidate matching existing multipart HTTP service shape. Each method
// constructs a fresh machine client; persistent work is read from canonical
// SQL, never from a client-supplied provider ID or isolate-local session.
import {createCanonicalMachineRpc,type CanonicalTransferRpc} from './canonical-machine-rpc.ts';
import {createHostedMachineTokenProvider,type HostedMachineConfig} from './hosted-machine-token-provider.ts';
import {createCanonicalProviderAttempt,type CanonicalProviderScope,type CanonicalDispatchPort,type CanonicalDispatchIntent} from './canonical-provider-attempt.ts';
import {buildDestinationManifest,parseScopedByosKeyConfig,type ByosTransferConfig} from './destination-manifest.ts';
import {validateMultipartScope,type MultipartScope} from './multipart-orchestrator.ts';
import {parseMultipartProgress,parsePartIntent,planMultipart,type PartIntent} from './multipart-contract.ts';
import {claimProjection,receipt} from './transfer-projections.ts';
import {parseOutputReceipt} from './output-transfer-repository.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import {createHash} from 'node:crypto';
const fail=():never=>{throw Error('CANONICAL_MULTIPART_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
type Config=Readonly<{managed:readonly ByosTransferConfig[];byos:readonly ByosTransferConfig[];
 verifyActor:()=>Promise<VerifiedActor>;intentKey:Uint8Array;providerHttp:typeof fetch}>&(Readonly<{rpc:CanonicalTransferRpc}>|Readonly<{machine:HostedMachineConfig;machineHttp:typeof fetch}>);
export function createCanonicalMultipartTransfer(config:Config){
 if(!(config.intentKey instanceof Uint8Array)||config.intentKey.byteLength!==32||
 typeof config.verifyActor!=='function'||typeof config.providerHttp!=='function')return fail();
 const rpcFactory=(()=>{
  if('rpc' in config){const rpc=config.rpc;if(typeof rpc!=='function')return fail();return ()=>rpc;}
  if(config.machine.purpose!=='transfer'||typeof config.machineHttp!=='function')return fail();
  const machine=Object.freeze({...config.machine}),http=config.machineHttp;
  return ()=>createCanonicalMachineRpc(machine,createHostedMachineTokenProvider(machine,http),http);
 })();
 const managed=config.managed.map(parseScopedByosKeyConfig),byos=config.byos.map(parseScopedByosKeyConfig);
 const manifest=Object.freeze(buildDestinationManifest(managed,byos).map(x=>Object.freeze(x)));
 const destinations=new Map([...managed,...byos].map(x=>[x.destinationId,Object.freeze(x)]));
 const key=new Uint8Array(config.intentKey),verify=config.verifyActor,providerHttp=config.providerHttp;
 function context(input:MultipartScope,signal:AbortSignal){
  const s=Object.freeze(validateMultipartScope(input)),rpc=rpcFactory();
  let actor:Readonly<VerifiedActor>|undefined;
  const common={p_manifest:manifest},args={p_submission:s.submissionId,p_draft:s.draftId,p_res:s.reservationId,p_case_revision:s.caseRevision,p_revision:s.revision};
  async function live(){
   if(signal.aborted)return fail();const a=await verify();
   if(!id(a?.principalId)||!id(a?.sessionId)||signal.aborted||actor&&(a.principalId!==actor.principalId||a.sessionId!==actor.sessionId))return fail();
   actor=Object.freeze({principalId:a.principalId,sessionId:a.sessionId});
   return {...common,p_actor:a.principalId,p_session:a.sessionId};
  }
  async function work(sid:string){
   if(!id(sid))return fail();
   const raw=await rpc('multipartWork',{...await live(),...args,p_attempt:sid});
   if(!exact(raw,'claim,dispatchable,fingerprint,generation,intents,mode,progress,providerId,slotId'))return fail();
   const w=raw as Record<string,unknown>,claim=claimProjection(w.claim,s.reservationId,s.revision),progress=parseMultipartProgress(w.progress),g=planMultipart(claim.expectedBytes);
   const destination=destinations.get(claim.destinationId),binding=manifest.find(x=>x.destinationId===claim.destinationId);
   if(!exact(w.claim,'allowedMimeTypes,attemptId,destinationId,draftRevision,expectedBytes,expectedMime,expectedSha256,expiresAt,objectId,reservationId')||
    claim.attemptId!==sid||progress.sessionId!==sid||progress.bytes!==claim.expectedBytes||progress.partBytes!==g.partBytes||progress.partCount!==g.partCount||
    !id(w.slotId)||!destination||!binding||w.mode!==binding.mode||w.fingerprint!==binding.fingerprint||!actor||
    typeof w.dispatchable!=='boolean'||!(w.providerId===null||opaque(w.providerId))||!(w.generation===null||opaque(w.generation))||
    !Array.isArray(w.intents)||w.intents.length!==progress.confirmedParts||progress.bytes>MAX_STAGED_BYTES||
    Date.now()>=claim.expiresAt||signal.aborted)return fail();
   const parts=Object.freeze(w.intents.map((x,i)=>{const p=Object.freeze(parsePartIntent(x,g));if(p.partNumber!==i+1)return fail();return p;}));
   if((progress.state==='start_pending')!==(w.providerId===null)||w.generation!==null&&
    (w.generation!==w.providerId||progress.state!=='finalize_pending'||progress.confirmedParts!==g.partCount||w.dispatchable)||
    w.dispatchable&&progress.pendingPart!==null)return fail();
   const scope:CanonicalProviderScope=Object.freeze({claim:Object.freeze({...claim,allowedMimeTypes:Object.freeze([...claim.allowedMimeTypes])}),
    actor,submissionId:s.submissionId,draftId:s.draftId,caseRevision:s.caseRevision,slotId:w.slotId,mode:binding.mode,fingerprint:binding.fingerprint,
    transferKind:'multipart',partBytes:g.partBytes,partCount:g.partCount});
   return Object.freeze({scope,destination,slotId:w.slotId,progress:Object.freeze(progress),providerId:w.providerId,generation:w.generation,parts,dispatchable:w.dispatchable});
  }
  type Work=Awaited<ReturnType<typeof work>>;
  function adapter(w:Work,action:'start'|'part'|'finish'|'read',part?:PartIntent){
   let spent:CanonicalDispatchIntent|undefined,observed=false,marked=false;
   const assert=(scope:CanonicalProviderScope,i:CanonicalDispatchIntent)=>{
    if(JSON.stringify(scope)!==JSON.stringify(w.scope)||i.attemptId!==w.scope.claim.attemptId||i.action!==action||
     i.providerId!==w.providerId||i.sequence!==(action==='start'?1:action==='part'?(part?.partNumber??-2)+1:w.progress.partCount+2)||
     i.partNumber!==(part?.partNumber??null)||i.partLength!==(part?.bytes??null)||i.partSha1!==(part?.sha1??null)||i.partSha256!==(part?.sha256??null)||
     JSON.stringify(i.finishParts)!==JSON.stringify(action==='finish'?w.parts:null))return fail();
   };
   const port:CanonicalDispatchPort={
    async spend(scope,i){
     assert(scope,i);if(spent||!w.dispatchable)return fail();spent=i;
     const result=await rpc('multipartSpend',{...await live(),p_attempt:i.attemptId,p_operation:i.operationId,p_sequence:i.sequence,p_action:i.action,
      p_intent:i.intentDigest,p_part:i.partNumber,p_length:i.partLength,p_sha1:i.partSha1,p_sha256:i.partSha256,p_provider:i.providerId,p_parts:i.finishParts});
     if(result!==true&&result!==false)return fail();return result;
    },
    async observe(scope,o){
     assert(scope,o.operation);if(o.operation!==spent||observed||marked||action!=='start'&&o.providerId!==w.providerId)return fail();observed=true;
     const result=await rpc('multipartObserve',{...common,p_attempt:o.operation.attemptId,p_operation:o.operation.operationId,
      p_intent:o.operation.intentDigest,p_result:o.resultDigest,p_generation:o.providerId});
     if(result!==true&&result!==false)return fail();return result;
    },
    async unknown(scope,i){
     assert(scope,i);if(i!==spent||marked)return fail();marked=true;
     if(await rpc('multipartUnknown',{...common,p_attempt:i.attemptId,p_operation:i.operationId,p_intent:i.intentDigest})!==true)return fail();
    }
   };
   if(action==='read'&&!opaque(w.generation))return fail();
   return createCanonicalProviderAttempt({scope:w.scope,destination:w.destination,intentKey:key,port,http:providerHttp,
    ...(action==='read'?{stored:{objectId:w.scope.claim.objectId,generation:w.generation as string}}:{})});
  }
  return {rpc,live,work,adapter,args,s};
 }
 return Object.freeze({
  async begin(input:MultipartScope,signal:AbortSignal){
   const c=context(input,signal);
   const existing=await c.rpc('multipartDiscover',{...await c.live(),...c.args});
   let sid:string;
   if(existing===null){
    const raw=await c.rpc('claim',{...await c.live(),...c.args,p_kind:'multipart'});
    const claim=claimProjection(raw,c.s.reservationId,c.s.revision),projection=raw as Record<string,unknown>;
    if(projection.caseRevision!==c.s.caseRevision||projection.transferKind!=='multipart')return fail();
    sid=claim.attemptId;
   }else{
    const progress=parseMultipartProgress(existing);sid=progress.sessionId;
   }
   const w=await c.work(sid);
   // Acknowledged start or unresolved spent start: return canonical progress,
   // never send a second start. A reserved attempt with no spent operation
   // may compete for its FIRST durable spend, under the SQL lock.
   if(w.progress.state!=='start_pending'||!w.dispatchable)return w.progress;
   if(w.providerId!==null)return fail();
   const result=await c.adapter(w,'start').start(signal),after=await c.work(sid);
   if(after.providerId!==result.providerId||after.progress.state!=='uploading'||after.generation!==null)return fail();
   return after.progress;
  },
  async status(input:MultipartScope,sid:string,signal:AbortSignal){return (await context(input,signal).work(sid)).progress;},
  async uploadPart(input:MultipartScope,sid:string,intent:PartIntent,source:Uint8Array,signal:AbortSignal){
   if(!(source instanceof Uint8Array)||source.byteLength<1||source.byteLength>MAX_STAGED_BYTES)return fail();
   const body=Buffer.from(source),pinned={...intent},c=context(input,signal),w=await c.work(sid),part=parsePartIntent(pinned,w.progress);
   if(body.length!==part.bytes||createHash('sha1').update(body).digest('hex')!==part.sha1||createHash('sha256').update(body).digest('hex')!==part.sha256)return fail();
   // Read-only repeat of an acknowledged identical part is not another write.
   if(part.partNumber<=w.parts.length){
    if(JSON.stringify(part)!==JSON.stringify(w.parts[part.partNumber-1]))return fail();return w.progress;
   }
   if(!w.dispatchable||w.progress.state!=='uploading'||!opaque(w.providerId)||part.partNumber!==w.parts.length+1)return fail();
   await c.adapter(w,'part',part).part(w.providerId,part,body,signal);
   const after=await c.work(sid);
   if(after.providerId!==w.providerId||after.progress.confirmedParts<part.partNumber||
    JSON.stringify(after.parts[part.partNumber-1])!==JSON.stringify(part))return fail();return after.progress;
  },
  async finish(input:MultipartScope,sid:string,signal:AbortSignal){
   const c=context(input,signal),w=await c.work(sid);
   if(opaque(w.generation))return Object.freeze({progress:w.progress,providerFinished:true as const});
   if(!w.dispatchable||!opaque(w.providerId)||w.progress.state!=='uploading'||w.parts.length!==w.progress.partCount)return fail();
   const ref=await c.adapter(w,'finish').finish(w.providerId,w.parts,signal),after=await c.work(sid);
   if(after.generation!==ref.generation||after.progress.state!=='finalize_pending')return fail();
   return Object.freeze({progress:after.progress,providerFinished:true as const});
  },
  async commit(input:MultipartScope,sid:string,signal:AbortSignal){
   const c=context(input,signal);
   if(!id(sid))return fail();
   const prior=await c.rpc('receipt',{...await c.live(),...c.args,p_kind:'multipart',p_attempt:sid,p_bytes:null,p_sha256:null});
   if(prior!==null){
    if(c.s.draftId===null&&!exact(prior,'attachmentId,bytes,mime,revision,slotId,submissionId'))return fail();
    const parsed=receipt(prior,c.s.submissionId,c.s.revision);
    if(parsed.bytes<=5000000||signal.aborted)return fail();
    return Object.freeze(c.s.draftId===null?parsed:parseOutputReceipt(prior,c.s.submissionId,c.s.draftId,c.s.revision,parsed.bytes));
   }
   const w=await c.work(sid);
   if(!opaque(w.generation)||w.progress.state!=='finalize_pending'||w.parts.length!==w.progress.partCount)return fail();
   const {ref,evidence}=await c.adapter(w,'read').verifyStored(signal);
   if(ref.generation!==w.generation||signal.aborted)return fail();
   const raw=await c.rpc('multipartPublish',{...await c.live(),p_attempt:sid,p_generation:ref.generation,
    p_bytes:evidence.bytes,p_sha256:evidence.sha256,p_mime:evidence.mime});
   const result=c.s.draftId===null?receipt(raw,c.s.submissionId,c.s.revision):parseOutputReceipt(raw,c.s.submissionId,c.s.draftId,c.s.revision,w.progress.bytes);
   if(c.s.draftId===null&&!exact(raw,'attachmentId,bytes,mime,revision,slotId,submissionId')||
    result.slotId!==w.slotId||result.bytes!==w.progress.bytes||result.mime!==w.scope.claim.expectedMime)return fail();
   return Object.freeze(result);
  }
 });
}
