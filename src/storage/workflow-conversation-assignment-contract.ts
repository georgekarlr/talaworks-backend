// Shared conversation and owner-assignment wire validators. Role is fixed
// by signed operation, not selected by the caller.
import {storageId} from './user-storage-repository-scope.ts';
export const CONVERSATION_OPERATIONS=["applicantChatPage","applicantChatSend","staffChatPage","staffChatSend"] as const;
export const ASSIGNMENT_OPERATIONS=["ownerAssignmentRoster","ownerAssignmentDetail","ownerAssignmentSet"] as const;
export type ConversationOperation=typeof CONVERSATION_OPERATIONS[number];
export type AssignmentOperation=typeof ASSIGNMENT_OPERATIONS[number];
export const isConversationOperation=(x:string):x is ConversationOperation=>(CONVERSATION_OPERATIONS as readonly string[]).includes(x);
export const isAssignmentOperation=(x:string):x is AssignmentOperation=>(ASSIGNMENT_OPERATIONS as readonly string[]).includes(x);
export const conversationWrite=(x:string)=>x==='applicantChatSend'||x==='staffChatSend';
export const assignmentWrite=(x:string)=>x==='ownerAssignmentSet';
export const CONVERSATION_WRITE_BYTES=12288,CONVERSATION_PAGE_BYTES=65536,ASSIGNMENT_WRITE_BYTES=8192,ASSIGNMENT_RESULT_BYTES=16384;
const fail=():never=>{throw Error('WORKFLOW_CONVERSATION_OR_ASSIGNMENT_UNAVAILABLE');};
function exact(raw:unknown,keys:readonly string[]){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==[...keys].sort().join(','))return fail();return raw as Record<string,unknown>;
}
const integer=(x:unknown,max=2147483647):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=1&&x<=max;
const text=(x:unknown,max:number):x is string=>typeof x==='string'&&Array.from(x).length<=max;
const bytes=(x:unknown)=>new TextEncoder().encode(JSON.stringify(x)).byteLength;
const scope=['organizationId','groupId','applicationId','visitId'];
const match=(v:Record<string,unknown>,q:Record<string,unknown>,fields:readonly string[])=>{for(const k of fields)if(v[k]!==q[k])return fail();};
export function parseConversationCommand(op:ConversationOperation,raw:unknown){
 const send=conversationWrite(op),q=exact(raw,[...scope,...(send?['stepInstanceId','requestKey','body']:['before','limit'])]);
 for(const k of scope)if(!storageId(q[k]))return fail();
 if(send){
  if(!storageId(q.stepInstanceId)||!storageId(q.requestKey)||!text(q.body,2000)||!q.body.trim()||bytes(q)>CONVERSATION_WRITE_BYTES)return fail();
 }else if(!integer(q.limit,10)||!(q.before===null||integer(q.before,Number.MAX_SAFE_INTEGER)))return fail();
 return Object.freeze({...q});
}
function entry(raw:unknown,role:'applicant'|'staff'){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const v=exact(raw,['entryId','sequence','stepInstanceId','kind','author','mine','body','submissionId','officialStatus','createdAt',...('directions'in raw?['directions']:[])]);
 if(!storageId(v.entryId)||!storageId(v.stepInstanceId)||!integer(v.sequence,Number.MAX_SAFE_INTEGER)||typeof v.mine!=='boolean'||typeof v.createdAt!=='string'||v.createdAt.length>64||!Number.isFinite(Date.parse(v.createdAt)))return fail();
 if(v.kind==='message'){
  if(!['applicant','staff'].includes(String(v.author))||v.mine&&v.author!==role||!text(v.body,2000)||!v.body.trim()||v.submissionId!==null||v.officialStatus!==null||'directions'in v)return fail();
 }else{
  if(v.author!=='system'||v.mine||v.body!==null)return fail();
  if(['submission_requested','submission_received','submission_accepted'].includes(String(v.kind))){
   if(!storageId(v.submissionId)||v.officialStatus!==null||'directions'in v)return fail();
  }else{
   const valid=v.kind==='status_changed'?['awaiting_submission','in_review','approved','rejected'].includes(String(v.officialStatus)):v.kind==='step_changed'?v.officialStatus==='completed':v.kind==='group_changed'?v.officialStatus==='transferred':false;
   if(!valid||v.submissionId!==null||'directions'in v&&(!text(v.directions,2000)||!v.directions.trim()))return fail();
  }
 }
 return Object.freeze({...v});
}
export function parseConversationResult(op:ConversationOperation,raw:unknown,q:ReturnType<typeof parseConversationCommand>){
 const role=op.startsWith('applicant')?'applicant':'staff';
 if(conversationWrite(op)){
  const v=entry(raw,role);
  if(v.kind!=='message'||v.author!==role||v.mine!==true||v.stepInstanceId!==q.stepInstanceId||v.body!==q.body)return fail();return v;
 }
 const p=exact(raw,['visitId','applicationId','visitRevision','visitState','currentStepInstanceId','canSend','items','nextBefore']);
 match(p,q,['visitId','applicationId']);
 if(!integer(p.visitRevision)||!['active','transferred','approved','rejected'].includes(String(p.visitState))||!(p.currentStepInstanceId===null||storageId(p.currentStepInstanceId))||
  p.canSend!==(p.currentStepInstanceId!==null)||p.canSend&&p.visitState!=='active'||!Array.isArray(p.items)||typeof q.limit!=='number'||p.items.length>q.limit||bytes(p)>CONVERSATION_PAGE_BYTES)return fail();
 let last=q.before;const ids=new Set<string>();
 const items=p.items.map(raw=>{const v=entry(raw,role);if(!storageId(v.entryId)||!integer(v.sequence,Number.MAX_SAFE_INTEGER)||ids.has(v.entryId)||last!==null&&(typeof last!=='number'||v.sequence>=last))return fail();ids.add(v.entryId);last=v.sequence;return v;});
 if(p.nextBefore!==null&&(p.nextBefore!==last||items.length!==q.limit))return fail();
 return Object.freeze({...p,items:Object.freeze(items)});
}
const base=['organizationId','groupId','version'];
function selection(mode:unknown,steps:unknown,max:number){
 if(!Array.isArray(steps)||steps.length>max||!steps.every(storageId)||new Set(steps).size!==steps.length||!['all','selected'].includes(String(mode))||mode==='all'&&steps.length!==0)return fail();
 return steps;
}
export function parseAssignmentCommand(op:AssignmentOperation,raw:unknown){
 const q=exact(raw,[...base,...(op==='ownerAssignmentRoster'?['after','limit']:op==='ownerAssignmentDetail'?['principalId']:['principalId','groupRevision','mode','stepIds','confirm'])]);
 if(!storageId(q.organizationId)||!storageId(q.groupId)||!integer(q.version))return fail();
 if(op==='ownerAssignmentRoster'){if(!integer(q.limit,10)||!(q.after===null||storageId(q.after)))return fail();}
 else{
  if(!storageId(q.principalId))return fail();
  if(op==='ownerAssignmentSet'){if(q.confirm!==true||!integer(q.groupRevision,2147483646)||bytes(q)>ASSIGNMENT_WRITE_BYTES)return fail();selection(q.mode,q.stepIds,128);}
 }
 return Object.freeze({...q});
}
export function parseAssignmentResult(op:AssignmentOperation,raw:unknown,q:ReturnType<typeof parseAssignmentCommand>){
 if(op==='ownerAssignmentRoster'){
  const p=exact(raw,['groupId','version','revision','items','nextAfter']);match(p,q,['groupId','version']);
  if(!integer(p.revision)||!Array.isArray(p.items)||typeof q.limit!=='number'||p.items.length>q.limit)return fail();
  let last=q.after;
  const items=p.items.map(raw=>{const v=exact(raw,['principalId','role']);if(!storageId(v.principalId)||!['Manager','Processor','Approver'].includes(String(v.role))||last!==null&&(typeof last!=='string'||v.principalId<=last))return fail();last=v.principalId;return Object.freeze({...v});});
  if(p.nextAfter!==null&&(p.nextAfter!==last||items.length!==q.limit))return fail();return Object.freeze({...p,items:Object.freeze(items)});
 }
 const v=exact(raw,['groupId','version','principalId','mode','stepIds','revision']);match(v,q,['groupId','version','principalId']);
 const steps=selection(v.mode,v.stepIds,384);
 if(!integer(v.revision)||bytes(v)>ASSIGNMENT_RESULT_BYTES)return fail();
 if(op==='ownerAssignmentSet'&&(typeof q.groupRevision!=='number'||v.revision!==q.groupRevision+1||v.mode!==q.mode||!Array.isArray(q.stepIds)||steps.length!==q.stepIds.length||steps.some(x=>!(q.stepIds as unknown[]).includes(x))))return fail();
 return Object.freeze({...v,stepIds:Object.freeze([...steps])});
}
