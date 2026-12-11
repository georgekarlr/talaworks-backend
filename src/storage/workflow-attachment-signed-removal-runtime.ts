// Dedicated cleanup composition candidate. No routes, environment reader,
// or shared upload credential source. Explicit injected quiescence authority.
import {createWorkflowPositiveRemovalAdapter} from './workflow-attachment-positive-removal-adapter.ts';
import {createWorkflowTerminalRemoval,parseWorkflowRemovalTarget} from './workflow-attachment-terminal-removal.ts';
import {parseWorkflowRemovalCommand,type WorkflowRemovalOperation} from './workflow-attachment-removal-command.ts';
import {parseProviderCredentialCatalog,type ProviderCredentialEntry} from './destination-manifest.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {createWorkflowProofSigner,WorkflowSignedCall} from './workflow-attachment-signed-contract.ts';
import {createWorkflowQuiescenceVerifier,type WorkflowQuiescenceAuthority} from './workflow-attachment-quiescence.ts';
import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_REMOVAL_UNCONFIRMED');};
type Config=Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;signal:AbortSignal;
 sign:ReturnType<typeof createWorkflowProofSigner>;transport:(call:WorkflowSignedCall,signal:AbortSignal)=>Promise<unknown>;
 // Dedicated cleanup-only catalog; never obtained from the ordinary worker.
 cleanupCatalog:readonly ProviderCredentialEntry<'cleanup'>[];
 multipartCleanupCatalog?:readonly ProviderCredentialEntry<'multipart-cleanup'>[];
 intentKey:Uint8Array;providerHttp:typeof fetch;
 quiescenceAuthority:WorkflowQuiescenceAuthority;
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
   const v=raw as Record<string,unknown>;
   if(v.kind!=='final'&&v.kind!=='unfinished')return fail();
   const finalKeys=parseProviderCredentialCatalog(c.cleanupCatalog,'cleanup');
   const multipartKeys=parseProviderCredentialCatalog(c.multipartCleanupCatalog??[],'multipart-cleanup');
   const finalIds=new Set(finalKeys.map(x=>x.config.accountId+'\n'+x.config.keyId));
   if(multipartKeys.some(x=>finalIds.has(x.config.accountId+'\n'+x.config.keyId)))return fail();
   if(!storageId(v.destinationId))return fail();
   const selected=(v.kind==='unfinished'?multipartKeys:finalKeys).find(x=>x.destination.destinationId===v.destinationId);if(!selected)return fail();
   const target=parseWorkflowRemovalTarget(raw,jobId,selected.destination);
   const verifyQuiescence=createWorkflowQuiescenceVerifier(c.quiescenceAuthority,actor,c.verify);
   await live();await verifyQuiescence(target,signal);
   const adapter=createWorkflowPositiveRemovalAdapter({destination:selected.destination,cleanupConfig:selected.config,http:c.providerHttp,verifyQuiescence});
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
