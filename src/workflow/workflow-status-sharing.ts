import {createHash,randomBytes} from 'node:crypto';

type ShareScope={organizationId:string;groupId:string;applicationId:string;visitId:string;noticeId:string};
type ShareCommand=ShareScope&({action:'inspect'}|{action:'create';confirm:true}|{action:'revoke';linkId:string;confirm:true});
export interface StatusShareRepository{
 // Bound to the authenticated session. Only the digest enters SQL.
 manage(input:ShareCommand,digest:string|null):Promise<unknown>;
 // Use a dedicated read transaction, never ambient browser credentials.
 status(digest:string):Promise<unknown>;
}
const fail=():never=>{throw Error('STATUS_LINK_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
function exact(raw:unknown,fields:string){
 const keys=fields.split(' ');
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).length!==keys.length||!keys.every(k=>Object.hasOwn(raw,k)))return fail();
 return raw as Record<string,unknown>;
}
function command(raw:unknown){
 const action=(raw as {action?:unknown})?.action;
 const fields='organizationId groupId applicationId visitId noticeId';
 const v=exact(raw,fields+' action'+(action==='inspect'?'':action==='create'?' confirm':' confirm linkId'));
 if(!fields.split(' ').every(key=>uuid(v[key]))||!['inspect','create','revoke'].includes(String(action))||
  typeof action!=='string'||action!=='inspect'&&v.confirm!==true||action==='revoke'&&!uuid(v.linkId))return fail();
 return Object.freeze({...v}) as ShareCommand;
}
const digest=(secret:string)=>createHash('sha256').update(secret).digest('hex');
export async function manageWorkflowStatusShare(repo:Pick<StatusShareRepository,'manage'>,input:unknown){
 try{
  const q=command(input);
  const secret=q.action==='create'?'tw1.'+randomBytes(32).toString('base64url'):null;
  const r=exact(await repo.manage(q,secret?digest(secret):null),'noticeId visitId linkId expiresAt allowed');
  if(r.noticeId!==q.noticeId||r.visitId!==q.visitId||typeof r.allowed!=='boolean'||
   (r.linkId===null?r.expiresAt!==null:!uuid(r.linkId)||typeof r.expiresAt!=='string'||!Number.isFinite(Date.parse(r.expiresAt)))||
   q.action==='create'&&(!r.allowed||r.linkId===null)||q.action==='revoke'&&r.linkId===q.linkId)return fail();
  return {...r,secret};
 }catch{return fail();}
}

export const statusHeaders={
 'Cache-Control':'private, no-store, max-age=0','Referrer-Policy':'no-referrer',
 'X-Content-Type-Options':'nosniff','X-Robots-Tag':'noindex, nofollow','Content-Type':'application/json'
};
// The private create response also requires no-store. Do not log request
// or response bodies. This candidate registers no hosted HTTP routes.
export async function publicWorkflowStatus(repo:Pick<StatusShareRepository,'status'>,request:Request):Promise<Response>{
 const unavailable=()=>new Response('{"error":"UNAVAILABLE"}',{status:404,headers:statusHeaders});
 try{
  const url=new URL(request.url);
  if(request.method!=='POST'||url.pathname!=='/api/v1/public/workflow-status'||url.search||request.signal.aborted||
   request.headers.has('authorization')||request.headers.has('cookie')||request.headers.get('content-type')!=='application/json'||
   request.headers.has('origin')&&request.headers.get('origin')!==url.origin)return unavailable();
  const reader=request.body?.getReader();
  if(!reader)return unavailable();
  const bytes=new Uint8Array(128);
  let offset=0;
  for(;;){
   const {value,done}=await reader.read();
   if(done)break;
   if(offset+value.byteLength>bytes.length){await reader.cancel();return unavailable();}
   bytes.set(value,offset);offset+=value.byteLength;
  }
  const {secret}=exact(JSON.parse(new TextDecoder().decode(bytes.subarray(0,offset))),'secret');
  if(typeof secret!=='string'||!/^tw1\.[a-zA-Z0-9_-]{43}$/.test(secret)||request.signal.aborted)return unavailable();
  const {status}=exact(await repo.status(digest(secret)),'status');
  if(request.signal.aborted||status!=='approved'&&status!=='rejected')return unavailable();
  return new Response(JSON.stringify({status}),{headers:statusHeaders});
 }catch{return unavailable();}
}
