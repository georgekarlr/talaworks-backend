// Staff-only command boundary. Never accept caller-selected access.
import {storageId} from './user-storage-repository-scope.ts';
import {parseApplicantCommand,parseApplicantResult,parseWorkflowUnitProgress,parseWorkflowVisitSummary} from './workflow-applicant-contract.ts';
export const STAFF_OPERATIONS=["staffVisits","staffSteps","staffUnits","staffUnitDetail","staffTemplates","staffRequestAdditional","staffAccept","staffRoutes","staffTransition"] as const;
export type StaffOperation=typeof STAFF_OPERATIONS[number];
export const isStaffOperation=(x:string):x is StaffOperation=>(STAFF_OPERATIONS as readonly string[]).includes(x);
export const STAFF_WRITE_BYTES=12288,STAFF_DETAIL_BYTES=1048576,STAFF_PAGE_BYTES=65536;
export const isStaffLargeDetail=(op:string)=>op==='workflow.staffUnitDetail';
export const staffWrite=(op:string)=>op==='staffRequestAdditional'||op==='staffTransition';
const fail=():never=>{throw Error('WORKFLOW_STAFF_UNAVAILABLE');};
const object=(x:unknown):x is Record<string,unknown>=>x!==null&&typeof x==='object'&&!Array.isArray(x);
function exact(raw:unknown,keys:readonly string[]){if(!object(raw)||Object.keys(raw).sort().join(',')!==[...keys].sort().join(','))return fail();return raw;}
const int=(x:unknown,min=1,max=2147483647):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const text=(x:unknown,max:number)=>typeof x==='string'&&Array.from(x).length<=max;
const bytes=(v:unknown)=>new TextEncoder().encode(JSON.stringify(v)).byteLength;
const scope=['organizationId','groupId','applicationId','visitId'],step=[...scope,'stepInstanceId'];
const keys:Record<StaffOperation,readonly string[]>={
 staffVisits:['organizationId','groupId','after','limit'],staffSteps:[...scope,'after','limit'],staffUnits:[...step,'after','limit'],
 staffUnitDetail:[...step,'submissionId','history'],staffTemplates:[...step,'after','limit'],
 staffRequestAdditional:[...step,'visitRevision','formId','requestKey','required','instructions','confirm'],
 staffAccept:[...step,'submissionId','visitRevision','stepRevision','submissionRevision','confirm'],
 staffRoutes:step,staffTransition:[...step,'routeId','visitRevision','stepRevision','requestKey','closeOptional','directionMode','directions','confirm']
};
const shared={staffSteps:'applicantSteps',staffUnits:'applicantUnits',staffUnitDetail:'applicantUnitDetail'} as const;
function sharedOperation(op:StaffOperation){return op==='staffSteps'||op==='staffUnits'||op==='staffUnitDetail'?shared[op]:null;}
export function parseStaffCommand(op:StaffOperation,raw:unknown){
 const common=sharedOperation(op);if(common)return parseApplicantCommand(common,raw);
 const q=exact(raw,keys[op]);
 for(const k of keys[op]){
  if(['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','formId','routeId','requestKey'].includes(k)&&!storageId(q[k]))return fail();
  if(['visitRevision','stepRevision','submissionRevision'].includes(k)&&!int(q[k]))return fail();
 }
 if('confirm'in q&&q.confirm!==true)return fail();
 if('limit'in q&&(!int(q.limit,1,10)||!(q.after===null||storageId(q.after))))return fail();
 if(op==='staffRequestAdditional'&&(typeof q.required!=='boolean'||!text(q.instructions,2000)||bytes(q)>STAFF_WRITE_BYTES))return fail();
 if(op==='staffTransition'){
  if(typeof q.closeOptional!=='boolean'||!['none','default','custom'].includes(String(q.directionMode))||bytes(q)>STAFF_WRITE_BYTES||
   (q.directionMode==='custom'?typeof q.directions!=='string'||!q.directions.trim()||!text(q.directions,2000):q.directions!==null))return fail();
 }
 return Object.freeze({...q});
}
const match=(v:Record<string,unknown>,q:Record<string,unknown>,fields:readonly string[])=>{for(const k of fields)if(v[k]!==q[k])return fail();};
const routes=['next_step','next_group','approve','reject'];
export function parseStaffResult(op:StaffOperation,raw:unknown,q:ReturnType<typeof parseStaffCommand>){
 const common=sharedOperation(op);
 if(common){
  const v=parseApplicantResult(common,raw,q);
  if(op==='staffUnitDetail'){
   if(!object(v))return fail();const p=parseWorkflowUnitProgress(v.progress,q);
   if(!['submitted','accepted'].includes(String(p.submissionState))&&(v.answers!==null||'conditional'in v&&(!object(v.conditional)||v.conditional.fieldVisibility!==null)))return fail();
  }
  return v;
 }
 if(op==='staffRequestAdditional'||op==='staffAccept'){
  const v=parseWorkflowUnitProgress(raw,q);
  if(op==='staffRequestAdditional'){
   // Original key replay can return a later revision/state.
   if(v.kind!=='additional'||v.required!==q.required||typeof q.visitRevision!=='number'||typeof v.visitRevision!=='number'||v.visitRevision<=q.visitRevision)return fail();
  }else if(v.submissionState!=='accepted'||typeof q.visitRevision!=='number'||typeof q.stepRevision!=='number'||typeof q.submissionRevision!=='number'||
   v.visitRevision!==q.visitRevision+1||v.stepRevision!==q.stepRevision+1||v.submissionRevision!==q.submissionRevision+1)return fail();
  return v;
 }
 if(op==='staffTransition'){
  const v=exact(raw,['applicationId','visitId','visitRevision','stepInstanceId','stepRevision','routeId','outcome','visitState','stepState','optionalClosed','next']);
  match(v,q,['applicationId','visitId','stepInstanceId','routeId']);
  if(typeof q.visitRevision!=='number'||typeof q.stepRevision!=='number'||v.visitRevision!==q.visitRevision+1||v.stepRevision!==q.stepRevision+1||
   !routes.includes(String(v.outcome))||!int(v.optionalClosed,0,Number.MAX_SAFE_INTEGER)||v.optionalClosed>0&&q.closeOptional!==true)return fail();
  const state=v.outcome==='next_step'?'active':v.outcome==='next_group'?'transferred':v.outcome==='approve'?'approved':'rejected';
  if(v.visitState!==state||v.stepState!==(v.outcome==='reject'?'rejected':'completed'))return fail();
  if(v.next!==null){if(v.outcome!=='next_step')return fail();const p=parseWorkflowUnitProgress(v.next,{applicationId:q.applicationId,visitId:q.visitId});if(p.visitRevision!==v.visitRevision||p.stepInstanceId===q.stepInstanceId||p.kind!=='primary')return fail();}
  return v;
 }
 if(op==='staffRoutes'){
  const v=exact(raw,['applicationId','visitId','stepInstanceId','visitRevision','stepRevision','ready','optionalOpen','outcomeDocumentsAvailable','outcomeDirectionsAvailable','routes']);
  match(v,q,['applicationId','visitId','stepInstanceId']);
  if(!int(v.visitRevision)||!int(v.stepRevision)||typeof v.ready!=='boolean'||!int(v.optionalOpen,0,Number.MAX_SAFE_INTEGER)||v.outcomeDocumentsAvailable!==false||
   typeof v.outcomeDirectionsAvailable!=='boolean'||!Array.isArray(v.routes)||!v.ready&&v.routes.length!==0||bytes(v)>STAFF_PAGE_BYTES)return fail();
  const ids=new Set<string>();
  for(const raw of v.routes){
   const x=exact(raw,['routeId','kind','targetGroupId','targetVersion','targetStepId','defaultDirections','allowDocuments']);
   if(!storageId(x.routeId)||ids.has(x.routeId)||!routes.includes(String(x.kind))||!text(x.defaultDirections,2000)||typeof x.allowDocuments!=='boolean')return fail();ids.add(x.routeId);
   if(x.kind==='next_group'){if(!storageId(x.targetGroupId)||!int(x.targetVersion)||!storageId(x.targetStepId))return fail();}
   else if(x.kind==='next_step'){if(!storageId(x.targetStepId)||!(x.targetGroupId===null||x.targetGroupId===q.groupId)||!(x.targetVersion===null||int(x.targetVersion)))return fail();}
   else if(x.targetGroupId!==null||x.targetVersion!==null||x.targetStepId!==null)return fail();
  }
  return v;
 }
 const p=exact(raw,op==='staffVisits'?['groupId','items','nextAfter']:['applicationId','visitId','stepInstanceId','visitRevision','stepRevision','items','nextAfter']);
 if(op==='staffVisits')match(p,q,['groupId']);else{match(p,q,['applicationId','visitId','stepInstanceId']);if(!int(p.visitRevision)||!int(p.stepRevision))return fail();}
 if(!Array.isArray(p.items)||typeof q.limit!=='number'||p.items.length>q.limit||bytes(p)>STAFF_PAGE_BYTES)return fail();
 let last=q.after;
 for(const raw of p.items){
  let id:unknown;
  if(op==='staffVisits')id=parseWorkflowVisitSummary(raw,{groupId:q.groupId}).visitId;
  else{const x=exact(raw,['formId','title']);if(!storageId(x.formId)||!text(x.title,80))return fail();id=x.formId;}
  if(typeof id!=='string'||last!==null&&(typeof last!=='string'||id<=last))return fail();last=id;
 }
 if(p.nextAfter!==null&&(p.nextAfter!==last||p.items.length!==q.limit))return fail();
 return p;
}
