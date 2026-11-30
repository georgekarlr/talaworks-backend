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
 if(Object.keys(p).sort().join(',')!=='items,submissionId'||p.submissionId!==submissionId||!Array.isArray(p.items)||p.items.length>15)return fail();
 const seen=new Set<string>();
 const items:ReleasedOutput[]=p.items.map(v=>{
  if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!=='attachmentId,available,bytes,label,mime,slotId'||!id(v.attachmentId)||seen.has(v.attachmentId)||!id(v.slotId)||typeof v.label!=='string'||v.label.trim().length===0||v.label.length>120||typeof v.bytes!=='number'||!Number.isSafeInteger(v.bytes)||v.bytes<1||v.bytes>10485760||!isAttachmentMime(v.mime)||typeof v.available!=='boolean')return fail();
  seen.add(v.attachmentId);
  return {attachmentId:v.attachmentId,slotId:v.slotId,label:v.label,bytes:v.bytes,mime:v.mime,available:v.available};
 });
 return {submissionId,items};
}
// Private candidate; no HTTP route or operational grant yet.
export function createReleasedOutputRepository(pool:TransferPool,verify:()=>Promise<VerifiedActor>,submissionId:string,manifest:readonly RuntimeDestination[]){
 if(!id(submissionId)||manifest.length===0)return fail();
 const bound=manifest.map(x=>({...x}));
 return {
  list:()=>transferTransaction(pool,verify,true,async c=>{
   const r=await c.query('SELECT tw_identity.released_output_list($1::uuid) AS value',[submissionId]);
   if(r.rows.length!==1)return fail();return parseReleasedOutputs(r.rows[0].value,submissionId);
  },bound),
  read:(attachmentId:string,resolve:(id:string)=>PrivateObjectStore|undefined,signal:AbortSignal)=>{
   if(!id(attachmentId))return fail();
   return readCommittedAttachment(()=>transferTransaction(pool,verify,true,async c=>{
    const r=await c.query('SELECT tw_identity.service_output_read_target($1::uuid,$2::uuid) AS value',[submissionId,attachmentId]);
    if(r.rows.length!==1)return fail();
    const t=parseDownloadTarget(r.rows[0].value,submissionId,attachmentId);
    if(!bound.some(x=>x.destinationId===t.destinationId))return fail();
    return t;
   },bound),resolve,signal);
  }
 };
}
