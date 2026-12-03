// Strict projection contract for a scoped conversation. No provider or
// principal identifiers, user-defined system events, or unverified files.
const fail=():never=>{throw Error('WORKFLOW_CONVERSATION_INVALID');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const seq=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=1;
const rev=(x:unknown):x is number=>seq(x)&&x<=2147483647;
const timestamp=(x:unknown):x is string=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$/.test(x)&&Number.isFinite(Date.parse(x));
const states=['active','transferred','approved','rejected'] as const;
type VisitState=typeof states[number];
type EventKind='submission_requested'|'submission_received'|'submission_accepted';
type StatusKind='status_changed'|'step_changed'|'group_changed';
type Status='awaiting_submission'|'in_review'|'completed'|'transferred'|'approved'|'rejected';
type Base={entryId:string;sequence:number;stepInstanceId:string;createdAt:string};
export type ChatEntry=Base&({kind:'message';author:'applicant'|'staff';mine:boolean;body:string;submissionId:null;officialStatus:null}|{kind:EventKind;author:'system';mine:false;body:null;submissionId:string;officialStatus:null}|{kind:StatusKind;author:'system';mine:false;body:null;submissionId:null;officialStatus:Status;directions?:string});
export type ChatPage={applicationId:string;visitId:string;visitRevision:number;visitState:VisitState;currentStepInstanceId:string|null;canSend:boolean;items:ChatEntry[];nextBefore:number|null};
export type ChatScope={applicationId:string;visitId:string;access:'applicant'|'staff';before:number|null;limit:number};
function obj(x:unknown,keys:string):Record<string,unknown>{
 if(!x||typeof x!=='object'||Array.isArray(x)||Object.keys(x).sort().join(',')!==keys)return fail();
 return x as Record<string,unknown>;
}
export function parseChatEntry(raw:unknown,access:'applicant'|'staff'):ChatEntry{
 const hasDirections=!!raw&&typeof raw==='object'&&Object.hasOwn(raw,'directions');
 const p=obj(raw,hasDirections?'author,body,createdAt,directions,entryId,kind,mine,officialStatus,sequence,stepInstanceId,submissionId':'author,body,createdAt,entryId,kind,mine,officialStatus,sequence,stepInstanceId,submissionId');
 if(hasDirections&&(typeof p.directions!=='string'||!p.directions.trim()||[...p.directions].length>2000||p.directions.includes('\0')))return fail();
 if(!id(p.entryId)||!id(p.stepInstanceId)||!seq(p.sequence)||!timestamp(p.createdAt)||typeof p.mine!=='boolean'||(access!=='applicant'&&access!=='staff'))return fail();
 const base={entryId:p.entryId,sequence:p.sequence,stepInstanceId:p.stepInstanceId,createdAt:p.createdAt};
 if(p.kind==='message'){
  if(hasDirections)return fail();
  if((p.author!=='applicant'&&p.author!=='staff')||p.mine&&p.author!==access||access==='applicant'&&p.author==='applicant'&&!p.mine||typeof p.body!=='string'||!p.body.trim()||[...p.body].length>2000||p.body.includes('\0')||p.submissionId!==null||p.officialStatus!==null)return fail();
  return {...base,kind:'message',author:p.author,mine:p.mine,body:p.body,submissionId:null,officialStatus:null};
 }
 if(p.author!=='system'||p.mine||p.body!==null)return fail();
 if(p.kind==='submission_requested'||p.kind==='submission_received'||p.kind==='submission_accepted'){
  if(hasDirections||!id(p.submissionId)||p.officialStatus!==null)return fail();
  return {...base,kind:p.kind,author:'system',mine:false,body:null,submissionId:p.submissionId,officialStatus:null};
 }
 if(p.submissionId!==null)return fail();
 const status=p.officialStatus;
 if(p.kind==='status_changed'&&(status==='awaiting_submission'||status==='in_review'||status==='approved'||status==='rejected')||p.kind==='step_changed'&&status==='completed'||p.kind==='group_changed'&&status==='transferred'){
  if(hasDirections&&(status==='awaiting_submission'||status==='in_review'))return fail();
  return {...base,kind:p.kind as StatusKind,author:'system',mine:false,body:null,submissionId:null,officialStatus:status as Status,...(hasDirections?{directions:p.directions as string}:{})};
 }
 return fail();
}
export function parseChatPage(raw:unknown,scope:ChatScope):ChatPage{
 const p=obj(raw,'applicationId,canSend,currentStepInstanceId,items,nextBefore,visitId,visitRevision,visitState');
 if(!id(scope.applicationId)||!id(scope.visitId)||!Number.isInteger(scope.limit)||scope.limit<1||scope.limit>50||scope.before!==null&&!seq(scope.before)||
 !id(p.applicationId)||!id(p.visitId)||p.applicationId!==scope.applicationId||p.visitId!==scope.visitId||!rev(p.visitRevision)||!states.includes(p.visitState as VisitState)||typeof p.canSend!=='boolean'||
 !(p.currentStepInstanceId===null||id(p.currentStepInstanceId))||p.canSend!==(p.currentStepInstanceId!==null)||p.visitState!=='active'&&p.canSend||!Array.isArray(p.items)||p.items.length>scope.limit)return fail();
 const items=p.items.map(e=>parseChatEntry(e,scope.access)),seen=new Set<string>();let last=scope.before??Infinity;
 for(const item of items){if(item.sequence>=last||seen.has(item.entryId))return fail();seen.add(item.entryId);last=item.sequence;}
 if(p.nextBefore!==null&&(!seq(p.nextBefore)||items.length!==scope.limit||p.nextBefore!==last))return fail();
 return {applicationId:p.applicationId,visitId:p.visitId,visitRevision:p.visitRevision,visitState:p.visitState as VisitState,currentStepInstanceId:p.currentStepInstanceId,canSend:p.canSend,items,nextBefore:p.nextBefore};
}
export function parseSentMessage(raw:unknown,scope:{access:'applicant'|'staff';stepInstanceId:string;body:string}){
 const e=parseChatEntry(raw,scope.access);
 if(e.kind!=='message'||!e.mine||e.author!==scope.access||e.stepInstanceId!==scope.stepInstanceId||e.body!==scope.body)return fail();
 return e;
}
