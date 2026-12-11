// Fixed private removal commands. No browser-supplied provider evidence.
import {storageId} from './user-storage-repository-scope.ts';
export type WorkflowRemovalOperation='removalApprove'|'removalTarget'|'removalSpend'|'removalTerminal';
const fail=():never=>{throw Error('WORKFLOW_REMOVAL_UNCONFIRMED');};
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
export function parseWorkflowRemovalCommand(op:WorkflowRemovalOperation,raw:unknown){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const p=raw as Record<string,unknown>,keys=Object.keys(p).sort().join(',');
 if(!storageId(p.jobId))return fail();
 if(op==='removalApprove'){
  if(keys!=='confirm,jobId'||p.confirm!==true)return fail();
  return Object.freeze({jobId:p.jobId,confirm:true});
 }
 if(op==='removalTarget'){
  if(keys!=='jobId')return fail();
  return Object.freeze({jobId:p.jobId});
 }
 if(!storageId(p.operationId)||!hash(p.intentDigest))return fail();
 if(op==='removalSpend'){
  if(keys!=='intentDigest,jobId,operationId')return fail();
  return Object.freeze({jobId:p.jobId,operationId:p.operationId,intentDigest:p.intentDigest});
 }
 if(op!=='removalTerminal'||keys!=='evidenceDigest,generation,intentDigest,jobId,operationId'||!hash(p.evidenceDigest)||typeof p.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(p.generation))return fail();
 return Object.freeze({jobId:p.jobId,operationId:p.operationId,intentDigest:p.intentDigest,generation:p.generation,evidenceDigest:p.evidenceDigest});
}
