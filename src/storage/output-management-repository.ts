import {isAttachmentMime} from './attachment-formats.ts';
import {transferTransaction} from './transfer-transaction.ts';
import type {TransferPool,VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const rev=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>=1&&x<=2147483646;
const fail=():never=>{throw Error('OUTPUT_MANAGEMENT_UNAVAILABLE');};
export type OutputCommand={kind:'create';caseRevision:number}|{kind:'take_over';draftId:string;caseRevision:number;revision:number;confirm:true}|{kind:'remove';draftId:string;reservationId:string;revision:number;confirm:true}|{kind:'approve_release';draftId:string;caseRevision:number;revision:number;reason:string;confirm:true};
export function parseOutputCommand(v:unknown):OutputCommand{
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 const p=v as Record<string,unknown>,keys=Object.keys(p).sort().join(',');
 switch(p.kind){
 case 'create':if(keys==='caseRevision,kind'&&rev(p.caseRevision))return {kind:'create',caseRevision:p.caseRevision};break;
 case 'take_over':if(keys==='caseRevision,confirm,draftId,kind,revision'&&id(p.draftId)&&rev(p.caseRevision)&&rev(p.revision)&&p.confirm===true)return {kind:'take_over',draftId:p.draftId,caseRevision:p.caseRevision,revision:p.revision,confirm:true};break;
 case 'remove':if(keys==='confirm,draftId,kind,reservationId,revision'&&id(p.draftId)&&id(p.reservationId)&&rev(p.revision)&&p.confirm===true)return {kind:'remove',draftId:p.draftId,reservationId:p.reservationId,revision:p.revision,confirm:true};break;
 case 'approve_release':if(keys==='caseRevision,confirm,draftId,kind,reason,revision'&&id(p.draftId)&&rev(p.caseRevision)&&rev(p.revision)&&p.confirm===true&&typeof p.reason==='string'&&p.reason.trim().length>0&&p.reason.length<=1000)return {kind:'approve_release',draftId:p.draftId,caseRevision:p.caseRevision,revision:p.revision,reason:p.reason.trim(),confirm:true};break;
 }
 return fail();
}
export function createOutputManagementRepository(pool:TransferPool,verify:()=>Promise<VerifiedActor>,submissionId:string,manifest:readonly RuntimeDestination[]){
 if(!id(submissionId)||!manifest.length)return fail();
 const pinned=manifest.map(x=>({...x}));
 function projection(v:unknown){
  if(!v||typeof v!=='object'||Array.isArray(v))return fail();
  const p=v as Record<string,unknown>;
  if(Object.keys(p).sort().join(',')!=='allowedCommands,caseRevision,draftId,items,policy,released,revision,slots,submissionId'||p.submissionId!==submissionId||!rev(p.caseRevision)||!(p.draftId===null||id(p.draftId))||!(p.revision===null||rev(p.revision))||(p.draftId===null)!==(p.revision===null)||typeof p.policy!=='string'||!['status_only','optional_files','required_files'].includes(p.policy)||!Array.isArray(p.slots)||p.slots.length>5||!Array.isArray(p.items)||typeof p.released!=='boolean'||!Array.isArray(p.allowedCommands)||p.allowedCommands.length>4)return fail();
  const items=p.items;
  // Allow only explicit DTO keys; do not relay arbitrary nested storage fields.
  const unique=(xs:string[])=>new Set(xs).size===xs.length;
  const count=(x:unknown,min:number,max:number)=>typeof x==='number'&&Number.isInteger(x)&&x>=min&&x<=max;
  for(const s of p.slots)if(!s||typeof s!=='object'||Object.keys(s).sort().join(',')!=='allowedMimeTypes,label,maxBytes,maxFiles,minFiles,slotId'||!id(s.slotId)||typeof s.label!=='string'||!s.label.trim()||s.label.length>80||!count(s.minFiles,0,Number.MAX_SAFE_INTEGER)||!(s.maxFiles===null||count(s.maxFiles,1,Number.MAX_SAFE_INTEGER)&&s.minFiles<=s.maxFiles)||!(s.maxBytes===null||count(s.maxBytes,1,Number.MAX_SAFE_INTEGER))||!Array.isArray(s.allowedMimeTypes)||!s.allowedMimeTypes.length||s.allowedMimeTypes.length>9||!s.allowedMimeTypes.every(isAttachmentMime)||!unique(s.allowedMimeTypes))return fail();
  for(const i of p.items)if(!i||typeof i!=='object'||Object.keys(i).sort().join(',')!=='bytes,canRemove,mime,reservationId,slotId,status'||!id(i.reservationId)||!id(i.slotId)||!count(i.bytes,1,10485760)||!isAttachmentMime(i.mime)||typeof i.canRemove!=='boolean'||!['reserved','expired','unconfirmed','committed','removal_pending'].includes(i.status)||i.status==='removal_pending'&&i.canRemove||!p.slots.some(s=>s.slotId===i.slotId&&(s.maxBytes===null||i.bytes<=s.maxBytes)&&s.allowedMimeTypes.includes(i.mime)))return fail();
  if(!unique(p.slots.map(s=>s.slotId))||!unique(p.items.map(i=>i.reservationId))||!unique(p.allowedCommands)||p.slots.some(s=>s.maxFiles!==null&&items.filter(i=>i.slotId===s.slotId).length>s.maxFiles))return fail();
  // Mirror the immutable SQL policy minimum; never coerce a malformed policy value.
  const requiredSlots=p.slots.some(s=>s.minFiles>0);
  if(p.policy==='required_files'&&!requiredSlots||p.policy==='optional_files'&&requiredSlots)return fail();
  const ready=p.items.every(i=>i.status==='committed')&&p.slots.every(s=>items.filter(i=>i.slotId===s.slotId).length>=s.minFiles);
  if(p.policy==='status_only'&&(p.draftId!==null||p.released||p.slots.length||p.items.length||p.allowedCommands.length)||p.policy!=='status_only'&&!p.slots.length||p.draftId===null&&(p.items.length||p.released||p.allowedCommands.some(c=>c!=='create'))||p.draftId!==null&&p.allowedCommands.includes('create')||p.allowedCommands.includes('take_over')&&p.items.length||p.allowedCommands.includes('approve_release')&&!ready||p.released&&(!ready||p.allowedCommands.length||p.items.some(i=>i.canRemove)))return fail();
  if(p.allowedCommands.some(c=>!['create','reserve','take_over','approve_release'].includes(c)))return fail();
  return p;
 }
 return {
  status:()=>transferTransaction(pool,verify,true,async c=>{
   const r=await c.query('SELECT tw_identity.staff_output_status($1::uuid) AS value',[submissionId]);
   if(r.rows.length!==1)return fail();return projection(r.rows[0].value);
  },pinned),
  command:(input:OutputCommand)=>transferTransaction(pool,verify,true,async c=>{
   const b=parseOutputCommand(input);
   const r=await c.query('SELECT tw_identity.service_output_command($1::uuid,$2::jsonb) AS value',[submissionId,JSON.stringify(b)]);
   if(r.rows.length!==1)return fail();
   const p=projection(r.rows[0].value);
   if('draftId' in b&&p.draftId!==b.draftId||b.kind==='create'&&p.draftId===null||b.kind==='approve_release'&&p.released!==true)return fail();
   return p;
  },pinned)
 };
}
