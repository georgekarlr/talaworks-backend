// Applicant-only JSON boundary; canonical form semantics remain in SQL.
import {storageId} from './user-storage-repository-scope.ts';
export const APPLICANT_OPERATIONS=["applicantAdmission","applicantStart","applicantSave","applicantSubmit","applicantJourneys","applicantVisits","applicantSteps","applicantUnits","applicantUnitDetail","applicantGuide"] as const;
export type ApplicantOperation=typeof APPLICANT_OPERATIONS[number];
export const isApplicantOperation=(x:string):x is ApplicantOperation=>(APPLICANT_OPERATIONS as readonly string[]).includes(x);
export const APPLICANT_WRITE_BYTES=14336;
export const APPLICANT_DETAIL_BYTES=1048576;
export const APPLICANT_PAGE_BYTES=65536;
export const isApplicantLargeDetail=(op:string)=>op==='workflow.applicantGuide'||op==='workflow.applicantUnitDetail';
export const applicantWrite=(op:string)=>op==='applicantSave'||op==='applicantSubmit';
const fail=():never=>{throw Error('WORKFLOW_APPLICANT_UNAVAILABLE');};
const integer=(x:unknown,max=2147483647):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=1&&x<=max;
const object=(x:unknown):x is Record<string,unknown>=>x!==null&&typeof x==='object'&&!Array.isArray(x);
function exact(x:unknown,keys:readonly string[]){
 if(!object(x)||Object.keys(x).sort().join(',')!==[...keys].sort().join(','))return fail();return x;
}
const scope=['organizationId','groupId','applicationId','visitId'];
const unit=[...scope,'stepInstanceId','submissionId'];
const write=[...unit,'visitRevision','stepRevision','submissionRevision','answers'];
const keys:Record<ApplicantOperation,readonly string[]>={
 applicantAdmission:['organizationId','groupId'],applicantStart:['organizationId','groupId','version','requestKey','confirm'],
 applicantGuide:['organizationId','groupId','version'],applicantJourneys:['organizationId','after','limit'],
 applicantVisits:['organizationId','applicationId','after','limit'],applicantSteps:[...scope,'after','limit'],
 applicantUnits:[...scope,'stepInstanceId','after','limit'],applicantUnitDetail:[...unit,'history'],
 applicantSave:write,applicantSubmit:[...write,'confirm']
};
const bytes=(v:unknown)=>new TextEncoder().encode(JSON.stringify(v)).byteLength;
export function parseApplicantCommand(op:ApplicantOperation,raw:unknown){
 const q=exact(raw,keys[op]);
 for(const k of keys[op]){
  if(['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','requestKey'].includes(k)&&!storageId(q[k]))return fail();
  if(['version','visitRevision','stepRevision','submissionRevision'].includes(k)&&!integer(q[k]))return fail();
 }
 if('confirm'in q&&q.confirm!==true||'history'in q&&typeof q.history!=='boolean')return fail();
 if('limit'in q&&(!integer(q.limit,10)||!(q.after===null||(op==='applicantVisits'||op==='applicantSteps'?integer(q.after):storageId(q.after)))))return fail();
 if(applicantWrite(op)&&(!object(q.answers)||bytes(q.answers)>12000||bytes(q)>APPLICANT_WRITE_BYTES))return fail();
 return Object.freeze({...q});
}
const stepStates=['awaiting_submission','in_review','completed','rejected'];
const unitStates=['awaiting_submission','draft','submitted','accepted','cancelled'];
const visitStates=['active','transferred','approved','rejected'];
const enumValue=(x:unknown,a:readonly string[])=>typeof x==='string'&&a.includes(x);
const text=(x:unknown,max:number)=>typeof x==='string'&&Array.from(x).length<=max;
const timestamp=(x:unknown)=>typeof x==='string'&&x.length<=64&&Number.isFinite(Date.parse(x));
const match=(v:Record<string,unknown>,q:Record<string,unknown>,fields:readonly string[])=>{
 for(const k of fields)if(v[k]!==q[k])return fail();
};
export function parseWorkflowUnitProgress(raw:unknown,q:Record<string,unknown>){
 const p=exact(raw,['applicationId','visitId','visitRevision','stepInstanceId','stepRevision','stepState','submissionId','submissionRevision','submissionState','kind','required']);
 for(const k of ['applicationId','visitId','stepInstanceId','submissionId'])if(!storageId(p[k])||k in q&&p[k]!==q[k])return fail();
 for(const k of ['visitRevision','stepRevision','submissionRevision'])if(!integer(p[k]))return fail();
 if(!enumValue(p.stepState,stepStates)||!enumValue(p.submissionState,unitStates)||!enumValue(p.kind,['primary','additional'])||typeof p.required!=='boolean')return fail();
 return p;
}
export function parseWorkflowVisitSummary(raw:unknown,q:Record<string,unknown>){
 const v=exact(raw,['applicationId','visitId','groupId','groupName','version','visitNumber','visitRevision','visitState','createdAt','current']);
 for(const k of ['applicationId','visitId','groupId'])if(!storageId(v[k])||k in q&&v[k]!==q[k])return fail();
 for(const k of ['version','visitNumber','visitRevision'])if(!integer(v[k]))return fail();
 if(!text(v.groupName,200)||!timestamp(v.createdAt)||!enumValue(v.visitState,visitStates))return fail();
 if(v.current!==null){
  const c=exact(v.current,['stepInstanceId','stepId','stepTitle','stepRevision','stepState','primarySubmissionId','primarySubmissionRevision','primarySubmissionState']);
  if(v.visitState!=='active'||!storageId(c.stepInstanceId)||!storageId(c.stepId)||!storageId(c.primarySubmissionId)||!integer(c.stepRevision)||!integer(c.primarySubmissionRevision)||
   !text(c.stepTitle,80)||!enumValue(c.stepState,['awaiting_submission','in_review'])||!enumValue(c.primarySubmissionState,unitStates))return fail();
 }
 return v;
}
export function parseApplicantResult(op:ApplicantOperation,raw:unknown,q:ReturnType<typeof parseApplicantCommand>){
 if(op==='applicantAdmission'){
  const v=exact(raw,['organizationId','groupId','version','title','canStart']);match(v,q,['organizationId','groupId']);
  if(!integer(v.version)||!text(v.title,80)||typeof v.canStart!=='boolean')return fail();return v;
 }
 if(op==='applicantStart'||applicantWrite(op)){
  const p=parseWorkflowUnitProgress(raw,q);
  if(applicantWrite(op)){
   if(typeof q.visitRevision!=='number'||typeof q.submissionRevision!=='number'||typeof q.stepRevision!=='number'||
    p.visitRevision!==q.visitRevision+1||p.submissionRevision!==q.submissionRevision+1||p.stepRevision!==q.stepRevision+(op==='applicantSubmit'?1:0)||
    p.submissionState!==(op==='applicantSubmit'?'submitted':'draft'))return fail();
  }
  return p;
 }
 if(op==='applicantGuide'){
  if(!object(raw))return fail();
  const v=raw.kind==='conditional'?exact(raw,['kind','organizationId','groupId','version','definition','guidance','conditions']):exact(raw,['organizationId','groupId','version','title','overview','referenceIds','steps']);
  match(v,q,['organizationId','groupId','version']);
  if(bytes(v)>APPLICANT_DETAIL_BYTES)return fail();
  if(v.kind==='conditional'){if(!object(v.definition)||!object(v.conditions)||!(v.guidance===null||object(v.guidance)))return fail();}
  else if(!text(v.title,80)||typeof v.overview!=='string'||!Array.isArray(v.referenceIds)||!Array.isArray(v.steps))return fail();
  return v;
 }
 if(op==='applicantUnitDetail'){
  if(!object(raw))return fail();
  const v=exact(raw,['progress','form','answers','requestInstructions','readyToProceed',...('conditional'in raw?['conditional']:[])]);
  parseWorkflowUnitProgress(v.progress,q);
  if(!object(v.form)||!(v.answers===null||object(v.answers))||!(v.requestInstructions===null||text(v.requestInstructions,2000))||typeof v.readyToProceed!=='boolean'||bytes(v)>APPLICANT_DETAIL_BYTES)return fail();
  if('conditional'in v){const c=exact(v.conditional,['visibilityRules','fieldVisibility']);if(!Array.isArray(c.visibilityRules)&&!object(c.visibilityRules))return fail();if(c.fieldVisibility!==null){const f=exact(c.fieldVisibility,['visibleFieldIds','hiddenFieldIds']);if(!Array.isArray(f.visibleFieldIds)||!Array.isArray(f.hiddenFieldIds)||![...f.visibleFieldIds,...f.hiddenFieldIds].every(storageId))return fail();}}
  return v;
 }
 const p=exact(raw,op==='applicantJourneys'?['items','nextAfter']:op==='applicantVisits'?['applicationId','items','nextAfter']:op==='applicantSteps'?['visit','items','nextAfter']:['visitId','stepInstanceId','visitRevision','stepRevision','items','nextAfter']);
 if(op==='applicantVisits')match(p,q,['applicationId']);
 if(op==='applicantSteps')parseWorkflowVisitSummary(p.visit,q);
 if(op==='applicantUnits'){match(p,q,['visitId','stepInstanceId']);if(!integer(p.visitRevision)||!integer(p.stepRevision))return fail();}
 if(!Array.isArray(p.items)||typeof q.limit!=='number'||p.items.length>q.limit||bytes(p)>APPLICANT_PAGE_BYTES)return fail();
 let last=q.after;
 for(const raw of p.items){
  let id:unknown;
  if(op==='applicantJourneys'){
   const v=exact(raw,['applicationId','createdAt','current']);id=v.applicationId;
   if(!storageId(id)||!timestamp(v.createdAt))return fail();if(v.current!==null)parseWorkflowVisitSummary(v.current,{applicationId:id});
  }else if(op==='applicantVisits'){id=parseWorkflowVisitSummary(raw,q).visitNumber;}
  else if(op==='applicantSteps'){
   const v=exact(raw,['stepInstanceId','stepId','title','sequence','revision','state']);id=v.sequence;
   if(!storageId(v.stepInstanceId)||!storageId(v.stepId)||!text(v.title,80)||!integer(id)||!integer(v.revision)||!enumValue(v.state,stepStates))return fail();
  }else{
   const v=exact(raw,['submissionId','title','kind','required','revision','state','optionalClosed','requestInstructions','submittedAt']);id=v.submissionId;
   if(!storageId(id)||!text(v.title,80)||!enumValue(v.kind,['primary','additional'])||typeof v.required!=='boolean'||!integer(v.revision)||!enumValue(v.state,unitStates)||typeof v.optionalClosed!=='boolean'||!(v.requestInstructions===null||text(v.requestInstructions,2000))||!(v.submittedAt===null||timestamp(v.submittedAt)))return fail();
  }
  if(last!==null&&!(typeof id==='number'&&typeof last==='number'&&id>last||typeof id==='string'&&typeof last==='string'&&id>last))return fail();last=id;
 }
 if(p.nextAfter!==null&&(p.nextAfter!==last||p.items.length!==q.limit))return fail();
 return p;
}
