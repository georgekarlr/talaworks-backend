import {ApiError} from './gateway.ts';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
import {ATTACHMENT_MIMES,isAttachmentMime} from '../storage/attachment-formats.ts';
const invalid=()=>{throw new ApiError(400,'INVALID_REQUEST');};
const object=(x:unknown):x is Record<string,unknown>=>!!x&&typeof x==='object'&&!Array.isArray(x);
const integer=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const id=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
export function attachmentPlanInput(b:Record<string,unknown>){
 if(Object.keys(b).sort().join(',')!=='confirm,destinationId,expectedRevision,mode,slots'||b.confirm!==true||!integer(b.expectedRevision,1,2147483646)||
 typeof b.mode!=='string'||!['none','talaworks_managed','byos'].includes(b.mode)||!(b.destinationId===null||id(b.destinationId))||!Array.isArray(b.slots)||b.slots.length>5)return invalid();
 if(b.mode==='none'?(b.destinationId!==null||b.slots.length!==0):b.slots.length===0)return invalid();
 const seen=new Set<string>();
 const slots=b.slots.map(f=>{
  if(!object(f)||Object.keys(f).sort().join(',')!=='allowedMimeTypes,label,maxBytes,maxFiles,minFiles,slotId'||!id(f.slotId)||seen.has(f.slotId.toLowerCase())||
  typeof f.label!=='string'||!f.label.trim()||f.label.length>80||!(f.maxBytes===null||integer(f.maxBytes,1,Number.MAX_SAFE_INTEGER))||!integer(f.minFiles,0,Number.MAX_SAFE_INTEGER)||!(f.maxFiles===null||integer(f.maxFiles,1,Number.MAX_SAFE_INTEGER)&&f.minFiles<=f.maxFiles)||
  !Array.isArray(f.allowedMimeTypes)||f.allowedMimeTypes.length<1||f.allowedMimeTypes.length>ATTACHMENT_MIMES.length||new Set(f.allowedMimeTypes).size!==f.allowedMimeTypes.length||
  f.allowedMimeTypes.some(x=>!isAttachmentMime(x)))return invalid();
  seen.add(f.slotId.toLowerCase());
  return {slotId:f.slotId.toLowerCase(),label:f.label.trim(),minFiles:f.minFiles,maxFiles:f.maxFiles,
   maxBytes:f.maxBytes,allowedMimeTypes:f.allowedMimeTypes};
 });
 return {p_revision:b.expectedRevision,p_payload:{confirm:true,mode:b.mode,destinationId:b.destinationId,slots}};
}

export function attachmentPublicationInput(b:Record<string,unknown>){
 if(Object.keys(b).sort().join(',')!=='confirm,expectedRevision'||b.confirm!==true||!integer(b.expectedRevision,1,2147483646))return invalid();
 return {p_revision:b.expectedRevision,p_confirm:true};
}
