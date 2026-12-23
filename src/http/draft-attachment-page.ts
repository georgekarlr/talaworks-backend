import {ApiError} from './gateway.ts';
import {pageCountsFitSlot,attachmentPageRequest,type AttachmentPageRequest} from './attachment-page.ts';
import {attachmentPlanInput} from './attachment-plan.ts';
import {isAttachmentMime} from '../storage/attachment-formats.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
type DraftPageRequest=AttachmentPageRequest&{revision:number};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const int=(v:unknown,min=0,max=Number.MAX_SAFE_INTEGER):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=min&&v<=max;
function record(v:unknown,keys:string):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)throw new ApiError(503,'SERVICE_UNAVAILABLE');
 return v as Record<string,unknown>;
}
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
export function draftPageRequest(submissionId:string,params:URLSearchParams):DraftPageRequest{
 const revision=params.get('revision')??'';
 if(params.getAll('revision').length!==1||!/^\d{1,10}$/.test(revision)||revision.startsWith('0')||!int(Number(revision),1,2147483646))throw new ApiError(400,'INVALID_REQUEST');
 const page=new URLSearchParams(params);page.delete('revision');
 return {...attachmentPageRequest(submissionId,page),revision:Number(revision)};
}
export function draftPageProjection(raw:unknown,request:DraftPageRequest){
 const p=record(raw,'cleanupAvailable,items,nextCursor,slots,summary');
 const s=record(p.summary,'activeCount,allocationWithinQuota,attachmentRequirementsMet,blockingCount,canUpload,revision,ruleVersion,slotCounts,submissionId');
 if(s.submissionId!==request.submissionId||s.revision!==request.revision||!int(s.ruleVersion,1,2147483646)||!int(s.activeCount)||!int(s.blockingCount)||s.blockingCount>s.activeCount||typeof s.canUpload!=='boolean'||typeof s.allocationWithinQuota!=='boolean'||typeof s.attachmentRequirementsMet!=='boolean'||typeof p.cleanupAvailable!=='boolean'||!Array.isArray(s.slotCounts)||!Array.isArray(p.items)||p.items.length>request.limit||!(p.nextCursor===null||id(p.nextCursor)))return fail();
 let slots;
 try{slots=attachmentPlanInput({confirm:true,expectedRevision:1,mode:'talaworks_managed',destinationId:null,slots:p.slots}).p_payload.slots;}catch{return fail();}
 const bySlot=new Map<string,{active:number;committed:number}>();
 let active=0n,committed=0n;
 if(s.slotCounts.length!==slots.length)return fail();
 for(const rawCount of s.slotCounts){
  const c=record(rawCount,'activeCount,committedCount,slotId');
  if(!id(c.slotId)||bySlot.has(c.slotId)||!slots.some(x=>x.slotId===c.slotId)||!int(c.activeCount)||!int(c.committedCount)||c.committedCount>c.activeCount)return fail();
  bySlot.set(c.slotId,{active:c.activeCount,committed:c.committedCount});active+=BigInt(c.activeCount);committed+=BigInt(c.committedCount);
 }
 if(active>BigInt(s.activeCount)||committed+BigInt(s.blockingCount)!==BigInt(s.activeCount)||p.items.length>s.activeCount)return fail();
 if(s.attachmentRequirementsMet&&(!s.canUpload||!s.allocationWithinQuota||s.blockingCount!==0||slots.some(x=>{const c=bySlot.get(x.slotId)!;return c.committed<Number(x.minFiles)||x.maxFiles!==null&&c.committed>Number(x.maxFiles);})))return fail();
 let last=request.after;
 const pageCounts=new Map<string,{active:number;committed:number}>();
 for(const rawItem of p.items){
  const x=record(rawItem,'attachmentId,bytes,canRemove,expiresAt,mime,reservationId,slotId,status');
  if(!id(x.reservationId)||last!==null&&x.reservationId<=last||!id(x.slotId)||!bySlot.has(x.slotId)||!int(x.bytes,1,MAX_STAGED_BYTES)||!int(x.expiresAt,1)||!isAttachmentMime(x.mime)||typeof x.status!=='string'||!['reserved','expired','unconfirmed','committed','removal_pending'].includes(x.status)||!(x.attachmentId===null||id(x.attachmentId))||(x.status==='committed')!==(x.attachmentId!==null)||typeof x.canRemove!=='boolean'||x.canRemove&&(!p.cleanupAvailable||x.status==='removal_pending'))return fail();
  last=x.reservationId;
  const count=pageCounts.get(x.slotId)??{active:0,committed:0};count.active++;if(x.status==='committed')count.committed++;pageCounts.set(x.slotId,count);
 }
 for(const [slot,count] of pageCounts){const full=bySlot.get(slot)!;if(!pageCountsFitSlot(count,full))return fail();}
 if(p.nextCursor!==null&&(p.items.length!==request.limit||p.nextCursor!==last))return fail();
 return p;
}
