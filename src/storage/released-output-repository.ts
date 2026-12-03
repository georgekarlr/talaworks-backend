import {ATTACHMENT_PAGE_MAX,type AttachmentPageRequest} from '../http/attachment-page.ts';
import {transferTransaction} from './transfer-transaction.ts';
import {parseDownloadTarget,readCommittedAttachment} from './attachment-download.ts';
import type {TransferPool,VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import {isAttachmentMime,type AttachmentMime} from './attachment-formats.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const fail=():never=>{throw Error('OUTPUT_READ_UNAVAILABLE');};
export type ReleasedOutput={attachmentId:string;slotId:string;label:string;bytes:number;mime:AttachmentMime;available:boolean};
export function parseReleasedOutputs(value:unknown,submissionId:string){
 if(!value||typeof value!=='object'||Array.isArray(value))return fail();
 const p=value as Record<string,unknown>;
 if(Object.keys(p).sort().join(',')!=='items,submissionId'||p.submissionId!==submissionId||!Array.isArray(p.items))return fail();
 const seen=new Set<string>();
 const items:ReleasedOutput[]=p.items.map(v=>{
  if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!=='attachmentId,available,bytes,label,mime,slotId'||!id(v.attachmentId)||seen.has(v.attachmentId)||!id(v.slotId)||typeof v.label!=='string'||v.label.trim().length===0||v.label.length>120||typeof v.bytes!=='number'||!Number.isSafeInteger(v.bytes)||v.bytes<1||v.bytes>10485760||!isAttachmentMime(v.mime)||typeof v.available!=='boolean')return fail();
  seen.add(v.attachmentId);
  return {attachmentId:v.attachmentId,slotId:v.slotId,label:v.label,bytes:v.bytes,mime:v.mime,available:v.available};
 });
 return {submissionId,items};
}
export function parseReleasedOutputPage(value:unknown,request:AttachmentPageRequest){
 if(!value||typeof value!=='object'||Array.isArray(value))return fail();
 const p=value as Record<string,unknown>;
 if(Object.keys(p).sort().join(',')!=='items,nextCursor,submissionId'||!Number.isInteger(request.limit)||request.limit<1||request.limit>ATTACHMENT_PAGE_MAX)return fail();
 const result=parseReleasedOutputs({submissionId:p.submissionId,items:p.items},request.submissionId);
 let last=request.after;
 if(result.items.length>request.limit)return fail();
 for(const item of result.items){
  if(item.attachmentId!==item.attachmentId.toLowerCase()||last!==null&&item.attachmentId<=last||item.label.length>80)return fail();
  last=item.attachmentId;
 }
 if(p.nextCursor!==null&&(!id(p.nextCursor)||p.nextCursor!==last||result.items.length!==request.limit))return fail();
 return {...result,nextCursor:p.nextCursor as string|null};
}
// Narrow candidate wrappers are gated separately from the legacy private reads.
export function createReleasedOutputRepository(pool:TransferPool,verify:()=>Promise<VerifiedActor>,submissionId:string,manifest:readonly RuntimeDestination[]){
 if(!id(submissionId)||manifest.length===0)return fail();
 const bound=manifest.map(x=>({...x}));
  const downloadTarget=(attachmentId:string,viaPage=false)=>{
   if(!id(attachmentId))return fail();
   return transferTransaction(pool,verify,true,async c=>{
    const r=await c.query(viaPage?'SELECT tw_identity.service_released_output_target($1::uuid,$2::uuid) AS value':'SELECT tw_identity.service_output_read_target($1::uuid,$2::uuid) AS value',[submissionId,attachmentId]);
    if(r.rows.length!==1)return fail();
    const t=parseDownloadTarget(r.rows[0].value,submissionId,attachmentId);
    if(!bound.some(x=>x.destinationId===t.destinationId))return fail();
    return t;
   },bound);
  };
 return {
  list:()=>transferTransaction(pool,verify,true,async c=>{
   const r=await c.query('SELECT tw_identity.released_output_list($1::uuid) AS value',[submissionId]);
   if(r.rows.length!==1)return fail();return parseReleasedOutputs(r.rows[0].value,submissionId);
  },bound),
  page:(after:string|null,limit:number)=>transferTransaction(pool,verify,true,async c=>{
   if(after!==null&&(!id(after)||after!==after.toLowerCase())||!Number.isInteger(limit)||limit<1||limit>ATTACHMENT_PAGE_MAX)return fail();
   const r=await c.query('SELECT tw_identity.service_released_output_page($1::uuid,$2::uuid,$3::integer) AS value',[submissionId,after,limit]);
   if(r.rows.length!==1)return fail();return parseReleasedOutputPage(r.rows[0].value,{submissionId,after,limit});
  },bound),
  downloadTarget,
  read:(attachmentId:string,resolve:(id:string)=>PrivateObjectStore|undefined,signal:AbortSignal,viaPage=false)=>readCommittedAttachment(()=>downloadTarget(attachmentId,viaPage),resolve,signal)
 };
}
