// Server-owned, single-use, in-memory bridge admission. No user token,
// credentials, request objects, or cross-isolate I/O are retained.
import {createHash,randomUUID} from 'node:crypto';
import type {IncomingMessage} from 'node:http';
import {ApiError} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
export const STORAGE_ADMISSION_HEADER='x-talaworks-internal-admission';
const deny=():never=>{throw new ApiError(403,'ACCESS_DENIED');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const hash=(x:string)=>createHash('sha256').update(x).digest('hex');
type Entry={actor:VerifiedActor;tokenHash:string;target:string;origin:string;method:string;expires:number};
export function createStorageBridgeAdmission(now=Date.now){
 const entries=new Map<string,Entry>();
 function issue(request:Request,actor:VerifiedActor){
  const auth=request.headers.get('authorization')??'';
  if(!/^Bearer [A-Za-z0-9._~-]{20,8192}$/.test(auth)||!uuid(actor?.principalId)||!uuid(actor?.sessionId)||request.headers.has(STORAGE_ADMISSION_HEADER))return deny();
  const time=now();for(const [k,v] of entries)if(v.expires<=time)entries.delete(k);
  if(entries.size>=8)throw new ApiError(429,'TRY_AGAIN_LATER');
  const key=randomUUID(),url=new URL(request.url);
  entries.set(key,{actor:{...actor},tokenHash:hash(auth.slice(7)),target:url.pathname+url.search,origin:url.origin,method:request.method,expires:time+10000});
  request.headers.set(STORAGE_ADMISSION_HEADER,key);
  return ()=>{entries.delete(key);};
 }
 function consume(req:Pick<IncomingMessage,'headers'|'url'|'method'>,token:string):VerifiedActor{
  const key=req.headers[STORAGE_ADMISSION_HEADER];
  if(!uuid(key))return deny();
  const entry=entries.get(key);entries.delete(key);
  if(!entry||entry.expires<=now()||entry.tokenHash!==hash(token)||entry.method!==req.method||typeof req.url!=='string')return deny();
  // The native Node bridge may expose an absolute URL rather than the
  // origin-form target. Accept only the exact original origin and target.
  const raw=req.url;
  if(raw!==entry.target&&raw!==entry.origin+entry.target)return deny();
  return {...entry.actor};
 }
 return Object.freeze({issue,consume});
}
