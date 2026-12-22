import {ApiError} from './gateway.ts';
import {isAttachmentMime} from '../storage/attachment-formats.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
export const ATTACHMENT_PAGE_MAX=100;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const id=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
export type AttachmentPageRequest={submissionId:string;after:string|null;limit:number};
function record(x:unknown):Record<string,unknown>|null{return x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Record<string,unknown>:null;}
const bad=()=>new ApiError(400,'INVALID_REQUEST');
const unavailable=()=>new ApiError(503,'SERVICE_UNAVAILABLE');
export function attachmentPageRequest(submissionId:string,params:URLSearchParams):AttachmentPageRequest{
 if(!id(submissionId)||[...params.keys()].some(k=>k!=='after'&&k!=='limit')||params.getAll('limit').length!==1||params.getAll('after').length>1)throw bad();
 const raw=params.get('limit')??'',after=params.get('after');
 if(!/^[1-9][0-9]{0,2}$/.test(raw)||Number(raw)>ATTACHMENT_PAGE_MAX||after!==null&&!id(after))throw bad();
 return {submissionId,after,limit:Number(raw)};
}
export function attachmentPageProjection(raw:unknown,request:AttachmentPageRequest){
 const p=record(raw);
 if(!p||Object.keys(p).sort().join(',')!=='items,nextCursor,submissionId'||p.submissionId!==request.submissionId||!Array.isArray(p.items)||p.items.length>request.limit||!(p.nextCursor===null||id(p.nextCursor)))throw unavailable();
 let last=request.after;
 const items=p.items.map(rawItem=>{
  const x=record(rawItem);
  if(!x||Object.keys(x).sort().join(',')!=='attachmentId,bytes,label,mime,slotId'||!id(x.attachmentId)||last!==null&&x.attachmentId<=last||!id(x.slotId)||typeof x.label!=='string'||x.label.length<1||x.label.length>80||typeof x.bytes!=='number'||!Number.isSafeInteger(x.bytes)||x.bytes<1||x.bytes>MAX_STAGED_BYTES||!isAttachmentMime(x.mime))throw unavailable();
  last=x.attachmentId;
  return {attachmentId:x.attachmentId,slotId:x.slotId,label:x.label,bytes:x.bytes,mime:x.mime};
 });
 if(p.nextCursor!==null&&(items.length!==request.limit||p.nextCursor!==last))throw unavailable();
 return {submissionId:request.submissionId,items,nextCursor:p.nextCursor};
}

type SlotCounts={active:number;committed:number};
// A page is a subset of each slot's committed and pending rows separately.
export function pageCountsFitSlot(page:SlotCounts,full:SlotCounts){
 return page.committed<=full.committed&&page.active-page.committed<=full.active-full.committed;
}
