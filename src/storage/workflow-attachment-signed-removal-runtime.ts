// Dedicated cleanup composition candidate. No routes, environment reader,
// or shared upload credential source. Explicit injected quiescence authority.
import {createWorkflowPositiveRemovalAdapter} from './workflow-attachment-positive-removal-adapter.ts';
import {createWorkflowTerminalRemoval,parseWorkflowRemovalTarget} from './workflow-attachment-terminal-removal.ts';
import {parseWorkflowRemovalCommand,type WorkflowRemovalOperation} from './workflow-attachment-removal-command.ts';
import {parseScopedByosKeyConfig,destinationFingerprint,type RuntimeDestination} from './destination-manifest.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {createWorkflowProofSigner,WorkflowSignedCall} from './workflow-attachment-signed-contract.ts';
import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_REMOVAL_UNCONFIRMED');};
type Target=ReturnType<typeof parseWorkflowRemovalTarget>;
type Config=Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;signal:AbortSignal;
 sign:ReturnType<typeof createWorkflowProofSigner>;transport:(call:WorkflowSignedCall,signal:AbortSignal)=>Promise<unknown>;
 // Dedicated cleanup-only catalog; never obtained from the ordinary worker.
 cleanupCatalog:readonly Readonly<{mode:RuntimeDestination['mode'];config:unknown}>[];
 multipartCleanupCatalog?:readonly Readonly<{mode:RuntimeDestination['mode'];config:unknown}>[];
 intentKey:Uint8Array;providerHttp:typeof fetch;
 assertQuiescent:(target:Target,signal:AbortSignal)=>Promise<boolean>;
}>;
export function createWorkflowSignedRemovalRuntime(c:Config){
 const actor=Object.freeze({...c.actor}),signal=c.signal;
 if(!storageId(actor.principalId)||!storageId(actor.sessionId)||!Array.isArray(c.cleanupCatalog)||c.cleanupCatalog.length>1024||
 !(c.intentKey instanceof Uint8Array)||c.intentKey.length!==32||c.intentKey.every(x=>x===0)||signal.aborted)return fail();
 let used=false;
 async function live(){const a=await c.verify();if(signal.aborted||a.principalId!==actor.principalId||a.sessionId!==actor.sessionId)return fail();}
 async function call(op:WorkflowRemovalOperation|'removalEvidence',q:unknown){
  await live();const proof=await c.sign(op,actor,{p_request:parseWorkflowRemovalCommand(op==='removalEvidence'?'removalTerminal':op,q)});
  if(proof.operation!=='workflow.'+op||signal.aborted)return fail();
  const raw=await c.transport(proof,signal);await live();return raw;
 }
 async function once<T>(fn:()=>Promise<T>){if(used||signal.aborted)return fail();used=true;return fn();}
 return Object.freeze({
  approve:(jobId:string)=>once(async()=>{
   const v=await call('removalApprove',{jobId,confirm:true});
   if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!=='jobId,status'||(v as Record<string,unknown>).jobId!==jobId||(v as Record<string,unknown>).status!=='removal-approved-held')return fail();
   return Object.freeze({jobId,status:'removal-approved-held' as const});
  }),
  remove:(jobId:string)=>once(async()=>{
   const raw=await call('removalTarget',{jobId});
   if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
   const v=raw as Record<string,unknown>,catalog=new Map<string,{destination:RuntimeDestination;config:ReturnType<typeof parseScopedByosKeyConfig>}>();
   if(v.kind!=='final'&&v.kind!=='unfinished')return fail();
   const source=v.kind==='unfinished'?c.multipartCleanupCatalog:c.cleanupCatalog;
   if(!Array.isArray(source)||source.length>1024)return fail();
   for(const entry of source){
    if(entry.mode!=='talaworks_managed'&&entry.mode!=='byos')return fail();
    const cfg=Object.freeze(parseScopedByosKeyConfig(entry.config));
    if(catalog.has(cfg.destinationId))return fail();
    catalog.set(cfg.destinationId,{config:cfg,destination:Object.freeze({destinationId:cfg.destinationId,mode:entry.mode,fingerprint:destinationFingerprint(entry.mode,cfg)})});
   }
   if(!storageId(v.destinationId))return fail();
   const selected=catalog.get(v.destinationId);if(!selected)return fail();
   const target=parseWorkflowRemovalTarget(raw,jobId,selected.destination);
   await live();if(await c.assertQuiescent(target,signal)!==true)return fail();
   const adapter=createWorkflowPositiveRemovalAdapter({destination:selected.destination,cleanupConfig:selected.config,http:c.providerHttp,assertQuiescent:c.assertQuiescent});
   const execute=createWorkflowTerminalRemoval({actor,verify:c.verify,signal,destination:selected.destination,intentKey:c.intentKey,
    target:async id=>{if(id!==jobId)return fail();return target;},
    spend:async(id,operationId,intentDigest)=>call('removalSpend',{jobId:id,operationId,intentDigest}),
    terminal:async(id,operationId,intentDigest,generation,evidenceDigest)=>{
     const q={jobId:id,operationId,intentDigest,generation,evidenceDigest};
     if(await call('removalEvidence',q)!==true)return fail();
     return call('removalTerminal',q);
    },
    remove:adapter});
   return execute(jobId);
  })
 });
}
