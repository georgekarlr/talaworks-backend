import {ATTACHMENT_MIMES,type AttachmentMime} from '../storage/attachment-formats.ts';
// Candidate contract for the ordered, unified form builder. These are request
// envelope bounds, not limits on stored attachment bytes or creator file counts.
export const MAX_FORM_DEFINITION_BYTES=65536;
export const MAX_FORM_ANSWER_BYTES=12000;
const fail=():never=>{throw Error('WORKFLOW_FORM_INVALID');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const id=(v:unknown):v is string=>typeof v==='string'&&uuid.test(v);
const positive=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const count=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0&&v<=2147483647;
const txt=(v:unknown,max:number,required=false):v is string=>typeof v==='string'&&[...v].length<=max&&(!required||v.trim().length>0)&&!v.includes('\0');
function record(v:unknown):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v as Record<string,unknown>;}
function keys(v:Record<string,unknown>,expected:string){if(Object.keys(v).sort().join(',')!==expected)return fail();}
function bounded(v:unknown,limit:number){const s=JSON.stringify(v);if(typeof s!=='string'||Buffer.byteLength(s,'utf8')>limit)return fail();}
type Common={id:string;label:string;description:string;required:boolean};
export type ValueField=Common&({type:'short_text'|'long_text'|'number'|'date'}|{type:'select'|'checkboxes';options:{id:string;label:string}[]});
export type AttachmentField=Common&{type:'attachment';minFiles:number;maxFiles:number|null;maxBytes:number|null;allowedMimeTypes:AttachmentMime[]};
export type UnifiedField=ValueField|AttachmentField;
export type UnifiedForm={title:string;instructions:string;fields:UnifiedField[]};
export function parseUnifiedForm(raw:unknown):UnifiedForm{
 bounded(raw,MAX_FORM_DEFINITION_BYTES);
 const p=record(raw);keys(p,'fields,instructions,title');
 if(!txt(p.title,80,true)||!txt(p.instructions,2000)||!Array.isArray(p.fields)||p.fields.length===0)return fail();
 const seen=new Set<string>();
 const fields=p.fields.map((raw):UnifiedField=>{
  const f=record(raw);
  if(!id(f.id)||seen.has(f.id)||!txt(f.label,80,true)||!txt(f.description,2000)||typeof f.required!=='boolean')return fail();
  seen.add(f.id);
  const base={id:f.id,label:f.label,description:f.description,required:f.required};
  if(f.type==='attachment'){
   keys(f,'allowedMimeTypes,description,id,label,maxBytes,maxFiles,minFiles,required,type');
   if(!count(f.minFiles)||!(f.maxFiles===null||count(f.maxFiles)&&f.maxFiles>=1&&f.maxFiles>=f.minFiles)||!(f.maxBytes===null||positive(f.maxBytes))||
    f.required!==(f.minFiles>0)||!Array.isArray(f.allowedMimeTypes)||f.allowedMimeTypes.length<1||new Set(f.allowedMimeTypes).size!==f.allowedMimeTypes.length||
    !f.allowedMimeTypes.every(m=>typeof m==='string'&&(ATTACHMENT_MIMES as readonly string[]).includes(m)))return fail();
   return {...base,type:'attachment',minFiles:f.minFiles,maxFiles:f.maxFiles,maxBytes:f.maxBytes,allowedMimeTypes:[...f.allowedMimeTypes] as AttachmentMime[]};
  }
  if(f.type==='select'||f.type==='checkboxes'){
   keys(f,'description,id,label,options,required,type');
   if(!Array.isArray(f.options)||f.options.length===0)return fail();
   const opts=new Set<string>();
   const options=f.options.map(raw=>{const o=record(raw);keys(o,'id,label');if(!id(o.id)||opts.has(o.id)||!txt(o.label,80,true))return fail();opts.add(o.id);return {id:o.id,label:o.label};});
   return {...base,type:f.type,options};
  }
  keys(f,'description,id,label,required,type');
  if(f.type!=='short_text'&&f.type!=='long_text'&&f.type!=='number'&&f.type!=='date')return fail();
  return {...base,type:f.type};
 });
 return {title:p.title,instructions:p.instructions,fields};
}
export type VerifiedAttachment={attachmentId:string;fieldId:string;bytes:number;mime:AttachmentMime};
// Attachment evidence is trusted server-side committed metadata only, never
// supplied by the applicant as proof of upload. No filenames or file contents.
export function validateUnifiedSubmission(form:UnifiedForm,rawAnswers:unknown,attachments:readonly VerifiedAttachment[],complete:boolean){
 const f=parseUnifiedForm(form);bounded(rawAnswers,MAX_FORM_ANSWER_BYTES);
 const answers=record(rawAnswers),byId=new Map(f.fields.map(x=>[x.id,x]));
 for(const k of Object.keys(answers)){const field=byId.get(k);if(!field||field.type==='attachment')return fail();}
 const seen=new Set<string>(),counts=new Map<string,number>();let meaningful=false;
 for(const raw of attachments){
  const a=record(raw);keys(a,'attachmentId,bytes,fieldId,mime');
  if(!id(a.attachmentId)||seen.has(a.attachmentId)||!id(a.fieldId)||!positive(a.bytes))return fail();
  const field=byId.get(a.fieldId);
  if(!field||field.type!=='attachment'||!field.allowedMimeTypes.includes(a.mime as AttachmentMime)||field.maxBytes!==null&&a.bytes>field.maxBytes)return fail();
  seen.add(a.attachmentId);counts.set(field.id,(counts.get(field.id)??0)+1);meaningful=true;
 }
 for(const field of f.fields){
  if(field.type==='attachment'){
   const n=counts.get(field.id)??0;
   if(field.maxFiles!==null&&n>field.maxFiles||complete&&n<field.minFiles)return fail();
   continue;
  }
  const x=answers[field.id];
  if(x===undefined||x===null){if(complete&&field.required)return fail();continue;}
  if(field.type==='short_text'||field.type==='long_text'){
   if(!txt(x,field.type==='short_text'?200:2000))return fail();
   if(x.trim()){meaningful=true;}else if(complete&&field.required)return fail();
  }else if(field.type==='number'){
   if(typeof x!=='number'||!Number.isFinite(x)||Math.abs(x)>1e12)return fail();meaningful=true;
  }else if(field.type==='date'){
   if(typeof x!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(x)||x.startsWith('0000'))return fail();
   const d=new Date(x+'T00:00:00.000Z');if(!Number.isFinite(d.getTime())||d.toISOString().slice(0,10)!==x)return fail();meaningful=true;
  }else if(field.type==='select'){
   if(!field.options.some(o=>o.id===x))return fail();meaningful=true;
  }else if(field.type==='checkboxes'){
   if(!Array.isArray(x)||new Set(x).size!==x.length||!x.every(v=>field.options.some(o=>o.id===v)))return fail();
   if(x.length)meaningful=true;else if(complete&&field.required)return fail();
  }
 }
 if(complete&&!meaningful)return fail();
 return {answers:{...answers},attachmentCount:seen.size};
}
