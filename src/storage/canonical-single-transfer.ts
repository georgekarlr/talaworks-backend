// Unregistered v2 single-transfer composition. Separate fixed RPC client
// so legacy machine operations are not silently broadened.
import {createCanonicalMachineRpc,type CanonicalTransferRpc} from './canonical-machine-rpc.ts';
import {createHostedMachineTokenProvider,type HostedMachineConfig} from './hosted-machine-token-provider.ts';
import {createCanonicalProviderAttempt,type CanonicalDispatchPort,type CanonicalProviderScope,type CanonicalDispatchIntent} from './canonical-provider-attempt.ts';
import {buildDestinationManifest,parseScopedByosKeyConfig,type ByosTransferConfig} from './destination-manifest.ts';
import {claimProjection,receipt} from './transfer-projections.ts';
import {parseOutputReceipt} from './output-transfer-repository.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import {createHash} from 'node:crypto';
const fail=():never=>{throw Error('CANONICAL_SINGLE_TRANSFER_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const rev=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>0&&x<2147483647;
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
type Config=Readonly<{
 managed:readonly ByosTransferConfig[];byos:readonly ByosTransferConfig[];
 verifyActor:()=>Promise<VerifiedActor>;intentKey:Uint8Array;
 // Dedicated trusted transports. No legacy runtime or generic proxy.
 providerHttp:typeof fetch;
}>&(Readonly<{rpc:CanonicalTransferRpc}>|Readonly<{machine:HostedMachineConfig;machineHttp:typeof fetch}>);
type Request=Readonly<{submissionId:string;draftId:string|null;reservationId:string;caseRevision:number|null;revision:number;bytes:Uint8Array}>;
export function createCanonicalSingleTransfer(config:Config){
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
 return Object.freeze({async transfer(input:Request,signal:AbortSignal){
  if(!input||!id(input.submissionId)||!id(input.reservationId)||!(input.draftId===null||id(input.draftId))||
   !(rev(input.caseRevision)||input.draftId!==null&&input.caseRevision===null)||!rev(input.revision)||input.draftId===null&&input.caseRevision!==input.revision||
   !(input.bytes instanceof Uint8Array)||input.bytes.byteLength<1||input.bytes.byteLength>MAX_STAGED_BYTES||signal.aborted)return fail();
  const {submissionId,draftId,reservationId,caseRevision,revision}=input,body=Buffer.from(input.bytes);
  const rpc=rpcFactory();
  let actor:Readonly<VerifiedActor>|undefined;
  const common={p_manifest:manifest};
  async function live(){
   const current=await verify();
   if(!id(current?.principalId)||!id(current?.sessionId)||signal.aborted||actor&&
    (actor.principalId!==current.principalId||actor.sessionId!==current.sessionId))return fail();
   actor=Object.freeze({principalId:current.principalId,sessionId:current.sessionId});
   return {...common,p_actor:actor.principalId,p_session:actor.sessionId};
  }
  try{
   // Read-only recovery of a committed receipt for the exact original request.
   // A null is NOT permission to repeat a prior upload; the one-use claim
   // remains authoritative. Lost lookup acknowledgment also fails closed.
   const prior=await rpc('receipt',{...await live(),p_submission:submissionId,p_draft:draftId,p_res:reservationId,
    p_case_revision:caseRevision,p_revision:revision,p_kind:'single',p_attempt:null,p_bytes:body.byteLength,
    p_sha256:createHash('sha256').update(body).digest('hex')});
   if(prior!==null){
    if(draftId===null&&!exact(prior,'attachmentId,bytes,mime,revision,slotId,submissionId'))return fail();
    const result=draftId===null?receipt(prior,submissionId,revision):parseOutputReceipt(prior,submissionId,draftId,revision,body.byteLength);
    if(result.bytes!==body.byteLength||signal.aborted)return fail();
    return Object.freeze(result);
   }
   const raw=await rpc('claim',{...await live(),p_submission:submissionId,p_draft:draftId,p_res:reservationId,
    p_case_revision:caseRevision,p_revision:revision,p_kind:'single'});
   const claim=claimProjection(raw,reservationId,revision),p=raw as Record<string,unknown>;
   const keys=['allowedMimeTypes','attemptId','caseRevision','destinationId','draftRevision','expectedBytes','expectedMime','expectedSha256','expiresAt','fingerprint','mode','objectId','partBytes','partCount','reservationId','slotId','transferKind',...(draftId===null?[]:['draftId','submissionId'])].sort().join(',');
   if(!exact(raw,keys)||!rev(p.caseRevision)||caseRevision!==null&&p.caseRevision!==caseRevision||!id(p.slotId)||p.transferKind!=='single'||p.partBytes!==null||p.partCount!==null||
    draftId!==null&&(p.draftId!==draftId||p.submissionId!==submissionId)||!actor)return fail();
   const destination=destinations.get(claim.destinationId),binding=manifest.find(x=>x.destinationId===claim.destinationId);
   if(!destination||!binding||p.mode!==binding.mode||p.fingerprint!==binding.fingerprint||
    body.byteLength!==claim.expectedBytes||createHash('sha256').update(body).digest('hex')!==claim.expectedSha256||
    signal.aborted||Date.now()>=claim.expiresAt)return fail();
   const scope:CanonicalProviderScope=Object.freeze({claim:Object.freeze({...claim,allowedMimeTypes:Object.freeze([...claim.allowedMimeTypes])}),
    actor,submissionId,draftId,caseRevision:p.caseRevision,slotId:p.slotId,mode:binding.mode,fingerprint:binding.fingerprint,transferKind:'single',partBytes:null,partCount:null});
   let operation:CanonicalDispatchIntent|undefined,observed=false,marked=false;
   const assert=(s:CanonicalProviderScope,i:CanonicalDispatchIntent)=>{
    if(JSON.stringify(s)!==JSON.stringify(scope)||i.attemptId!==claim.attemptId||i.sequence!==1||i.action!=='put'||
     i.partNumber!==null||i.partLength!==null||i.partSha1!==null||i.partSha256!==null||i.providerId!==null||i.finishParts!==null)return fail();
   };
   const port:CanonicalDispatchPort={
    async spend(s,i){
     assert(s,i);if(operation)return fail();operation=i;
     const v=await rpc('spend',{...await live(),p_attempt:i.attemptId,p_operation:i.operationId,p_sequence:i.sequence,p_action:i.action,
      p_intent:i.intentDigest,p_part:null,p_length:null,p_sha1:null,p_sha256:null});
     if(v!==true&&v!==false)return fail();return v;
    },
    async observe(s,o){
     assert(s,o.operation);
     if(o.operation!==operation||observed||marked)return fail();observed=true;
     const v=await rpc('observe',{...common,p_attempt:claim.attemptId,p_operation:o.operation.operationId,
      p_intent:o.operation.intentDigest,p_result:o.resultDigest,p_generation:o.providerId});
     if(v!==true&&v!==false)return fail();return v;
    },
    async unknown(s,i){
     assert(s,i);if(i!==operation||marked)return fail();marked=true;
     if(await rpc('unknown',{...common,p_attempt:claim.attemptId,p_operation:i.operationId,p_intent:i.intentDigest})!==true)return fail();
    }
   };
   const adapter=createCanonicalProviderAttempt({scope,destination,intentKey:key,port,http:providerHttp});
   const ref=await adapter.put(body,signal);
   const verified=await adapter.verifyStored(signal);
   if(ref.objectId!==verified.ref.objectId||ref.generation!==verified.ref.generation||signal.aborted)return fail();
   const rawReceipt=await rpc('publish',{...await live(),p_attempt:claim.attemptId,p_generation:verified.ref.generation,
    p_bytes:verified.evidence.bytes,p_sha256:verified.evidence.sha256,p_mime:verified.evidence.mime});
   const result=draftId===null?receipt(rawReceipt,submissionId,revision):parseOutputReceipt(rawReceipt,submissionId,draftId,revision,claim.expectedBytes);
   if(draftId===null&&!exact(rawReceipt,'attachmentId,bytes,mime,revision,slotId,submissionId')||
    result.slotId!==p.slotId||result.bytes!==claim.expectedBytes||result.mime!==claim.expectedMime)return fail();
   return Object.freeze(result);
  }catch{return fail();}
 }});
}
