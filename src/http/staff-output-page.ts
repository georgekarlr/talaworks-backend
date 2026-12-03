import {ApiError} from './gateway.ts';
import {attachmentPageRequest,type AttachmentPageRequest} from './attachment-page.ts';
import {attachmentPlanInput} from './attachment-plan.ts';
import {parseOutputCommand,type OutputCommand} from '../storage/output-management-repository.ts';
import {isAttachmentMime} from '../storage/attachment-formats.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const int=(x:unknown,min=0,max=Number.MAX_SAFE_INTEGER):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const revision=(x:unknown):x is number=>int(x,1,2147483646);
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const invalid=():never=>{throw new ApiError(400,'INVALID_REQUEST');};
function record(x:unknown,keys:string):Record<string,unknown>{
 if(!x||typeof x!=='object'||Array.isArray(x)||Object.keys(x).sort().join(',')!==keys)return fail();
 return x as Record<string,unknown>;
}
export type StaffPageRequest=AttachmentPageRequest&{caseRevision:number;revision:number|null;discover:boolean};
export function staffPageRequest(submissionId:string,params:URLSearchParams):StaffPageRequest{
 const c=params.get('caseRevision')??'',d=params.get('revision'),p=new URLSearchParams(params);
 if(params.getAll('caseRevision').length!==1||params.getAll('revision').length>1||!(/^[1-9][0-9]{0,9}$/.test(c)&&revision(Number(c)))||d!==null&&!( /^[1-9][0-9]{0,9}$/.test(d)&&revision(Number(d))))return invalid();
 p.delete('caseRevision');p.delete('revision');
 const page=attachmentPageRequest(submissionId,p);
 if(page.after!==null&&d===null)return invalid();
 return {...page,caseRevision:Number(c),revision:d===null?null:Number(d),discover:d===null};
}
export function staffCommandInput(raw:unknown){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='caseRevision,command')return invalid();
 const p=raw as Record<string,unknown>;
 if(!revision(p.caseRevision))return invalid();
 let command:OutputCommand;try{command=parseOutputCommand(p.command);}catch{return invalid();}
 if('caseRevision' in command&&command.caseRevision!==p.caseRevision||'draftId' in command&&!id(command.draftId)||command.kind==='remove'&&!id(command.reservationId))return invalid();
 return {caseRevision:p.caseRevision,command};
}
export function staffCommandReceipt(raw:unknown,submissionId:string,input:{caseRevision:number;command:OutputCommand}){
 const p=record(raw,'caseRevision,draftId,kind,released,revision,submissionId'),c=input.command;
 if(p.kind!==c.kind||p.submissionId!==submissionId||!id(p.draftId)||!revision(p.caseRevision)||!revision(p.revision)||typeof p.released!=='boolean'||'draftId' in c&&p.draftId!==c.draftId)return fail();
 if(c.kind==='approve_release'){
  if(!p.released||p.caseRevision!==input.caseRevision+1||p.revision!==c.revision)return fail();
 }else if(p.released||p.caseRevision!==input.caseRevision||'revision' in c&&p.revision!==c.revision+1)return fail();
 return p;
}
export function staffPageProjection(raw:unknown,r:StaffPageRequest){
 const p=record(raw,'allowedCommands,items,nextCursor,slots,summary');
 const s=record(p.summary,'activeCount,blockingCount,canReviewRelease,caseRevision,draftId,outputRequirementsMet,policy,released,revision,slotCounts,submissionId');
 if(s.submissionId!==r.submissionId||s.caseRevision!==r.caseRevision||!r.discover&&s.revision!==r.revision||!(s.draftId===null||id(s.draftId))||!(s.revision===null||revision(s.revision))||(s.draftId===null)!==(s.revision===null)||typeof s.policy!=='string'||!['status_only','optional_files','required_files'].includes(s.policy)||typeof s.released!=='boolean'||typeof s.outputRequirementsMet!=='boolean'||typeof s.canReviewRelease!=='boolean'||!int(s.activeCount)||!int(s.blockingCount)||!Array.isArray(s.slotCounts)||!Array.isArray(p.items)||p.items.length>r.limit||p.items.length>s.activeCount||!Array.isArray(p.allowedCommands)||p.allowedCommands.length>4||new Set(p.allowedCommands).size!==p.allowedCommands.length||p.allowedCommands.some(x=>!['create','reserve','take_over','approve_release'].includes(x))||!(p.nextCursor===null||id(p.nextCursor)))return fail();
 if(s.policy==='status_only'){
  if(s.draftId!==null||s.released||s.activeCount!==0||s.blockingCount!==0||s.outputRequirementsMet||s.canReviewRelease||s.slotCounts.length||p.items.length||p.allowedCommands.length||p.nextCursor!==null||!Array.isArray(p.slots)||p.slots.length)return fail();
  return p;
 }
 let slots;try{slots=attachmentPlanInput({confirm:true,expectedRevision:1,mode:'talaworks_managed',destinationId:null,slots:p.slots}).p_payload.slots;}catch{return fail();}
 if(s.slotCounts.length!==slots.length||s.policy==='required_files'&&!slots.some(x=>Number(x.minFiles)>0)||s.policy==='optional_files'&&slots.some(x=>Number(x.minFiles)>0))return fail();
 const counts=new Map<string,{active:number;committed:number}>();let active=0n,committed=0n;
 for(const rawCount of s.slotCounts){
  const c=record(rawCount,'activeCount,committedCount,slotId');
  if(!id(c.slotId)||counts.has(c.slotId)||!slots.some(x=>x.slotId===c.slotId)||!int(c.activeCount)||!int(c.committedCount)||c.committedCount>c.activeCount)return fail();
  counts.set(c.slotId,{active:c.activeCount,committed:c.committedCount});active+=BigInt(c.activeCount);committed+=BigInt(c.committedCount);
 }
 if(active>BigInt(s.activeCount)||committed+BigInt(s.blockingCount)!==BigInt(s.activeCount)||s.outputRequirementsMet&&(s.blockingCount!==0||slots.some(x=>{const c=counts.get(x.slotId)!;return c.committed<Number(x.minFiles)||x.maxFiles!==null&&c.committed>Number(x.maxFiles);}))||s.canReviewRelease&&(!s.outputRequirementsMet||s.released)||p.allowedCommands.includes('approve_release')!==s.canReviewRelease)return fail();
 if(s.draftId===null&&(s.activeCount!==0||s.released||s.outputRequirementsMet||s.canReviewRelease||p.items.length||p.nextCursor!==null||p.allowedCommands.some(x=>x!=='create'))||s.draftId!==null&&p.allowedCommands.includes('create')||p.allowedCommands.includes('take_over')&&s.activeCount!==0||s.released&&(!s.outputRequirementsMet||p.allowedCommands.length))return fail();
 let last=r.after;const pageCounts=new Map<string,{active:number;committed:number}>();
 for(const row of p.items){
  const x=record(row,'bytes,canRemove,mime,reservationId,slotId,status');
  if(!id(x.reservationId)||last!==null&&x.reservationId<=last||!id(x.slotId)||!int(x.bytes,1,10485760)||!isAttachmentMime(x.mime)||typeof x.status!=='string'||!['reserved','expired','unconfirmed','committed','removal_pending'].includes(x.status)||typeof x.canRemove!=='boolean'||x.canRemove&&(s.released||x.status==='removal_pending')||!slots.some(z=>z.slotId===x.slotId&&(z.maxBytes===null||Number(x.bytes)<=Number(z.maxBytes))&&(z.allowedMimeTypes as unknown[]).includes(x.mime)))return fail();
  last=x.reservationId;
  const c=pageCounts.get(x.slotId)??{active:0,committed:0};c.active++;if(x.status==='committed')c.committed++;pageCounts.set(x.slotId,c);
 }
 for(const [slot,c] of pageCounts){const full=counts.get(slot)!;if(c.active>full.active||c.committed>full.committed)return fail();}
 if(p.nextCursor!==null&&(p.items.length!==r.limit||p.nextCursor!==last))return fail();
 return p;
}
