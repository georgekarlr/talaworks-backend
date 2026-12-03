import {parseWorkflowProgress,type WorkflowProgress} from './workflow-progress.ts';
const fail=():never=>{throw Error('WORKFLOW_TRANSITION_INVALID');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const revision=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>=1&&x<=2147483647;
const outcomes=['next_step','next_group','approve','reject'] as const;
type Outcome=typeof outcomes[number];
export type TransitionScope={applicationId:string;visitId:string;stepInstanceId:string;routeId:string;visitRevision:number;stepRevision:number;outcome:Outcome};
export type TransitionReceipt={applicationId:string;visitId:string;stepInstanceId:string;routeId:string;visitRevision:number;stepRevision:number;outcome:Outcome;visitState:'active'|'transferred'|'approved'|'rejected';stepState:'completed'|'rejected';optionalClosed:number;next:WorkflowProgress|null};
export function parseTransitionReceipt(raw:unknown,expected:TransitionScope):TransitionReceipt{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='applicationId,next,optionalClosed,outcome,routeId,stepInstanceId,stepRevision,stepState,visitId,visitRevision,visitState')return fail();
 const p=raw as Record<string,unknown>;
 if(!expected||!id(p.applicationId)||!id(p.visitId)||!id(p.stepInstanceId)||!id(p.routeId)||!revision(p.visitRevision)||!revision(p.stepRevision)||
 !revision(expected.visitRevision)||!revision(expected.stepRevision)||p.visitRevision!==expected.visitRevision+1||p.stepRevision!==expected.stepRevision+1||
 p.applicationId!==expected.applicationId||p.visitId!==expected.visitId||p.stepInstanceId!==expected.stepInstanceId||p.routeId!==expected.routeId||
 !outcomes.includes(p.outcome as Outcome)||p.outcome!==expected.outcome||typeof p.optionalClosed!=='number'||!Number.isSafeInteger(p.optionalClosed)||p.optionalClosed<0)return fail();
 const outcome=p.outcome as Outcome,visitState=({next_step:'active',next_group:'transferred',approve:'approved',reject:'rejected'} as const)[outcome],stepState=outcome==='reject'?'rejected':'completed';
 if(p.visitState!==visitState||p.stepState!==stepState)return fail();
 let next:WorkflowProgress|null=null;
 if(outcome==='next_step'&&p.next!==null){
  next=parseWorkflowProgress(p.next);
  if(next.applicationId!==p.applicationId||next.visitId!==p.visitId||next.visitRevision!==p.visitRevision||next.stepInstanceId===p.stepInstanceId||
   next.stepRevision!==1||next.submissionRevision!==1||next.kind!=='primary'||!next.required||next.stepState!=='awaiting_submission'||next.submissionState!=='awaiting_submission')return fail();
 }else if(p.next!==null)return fail(); // Next-step details may be redacted by current staff assignment.
 return {applicationId:p.applicationId,visitId:p.visitId,stepInstanceId:p.stepInstanceId,routeId:p.routeId,visitRevision:p.visitRevision,stepRevision:p.stepRevision,outcome,visitState,stepState,optionalClosed:p.optionalClosed,next};
}
