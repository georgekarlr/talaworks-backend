import {createHash} from 'node:crypto';
import type {BridgeScope} from '../domain/bridge-handoff.ts';

export type Query = {
  query<T extends Record<string, unknown> = Record<string, unknown>>(sql:string, params?:unknown[]):Promise<{rows:T[]}>;
};
export type Database = Query & {transaction:<T>(run:(db:Query)=>Promise<T>)=>Promise<T>};
export const digest=(value:string)=>createHash('sha256').update(value).digest('hex');
export const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(v);
export const label=(v:unknown):v is string=>typeof v==='string'&&v.length>0&&v.length<=512&&v.trim()===v;
export const object=(v:unknown):v is Record<string,unknown>=>!!v&&typeof v==='object'&&!Array.isArray(v);
export const exact=(v:unknown,keys:string[]):v is Record<string,unknown>=>object(v)&&
  Object.keys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));

export class BridgeError extends Error {
  status:number;
  constructor(status:number,code:string){super(code);this.status=status;}
}
export function deny():never{throw new BridgeError(403,'denied');}
export function invalid():never{throw new BridgeError(400,'invalid');}
export function unauthenticated():never{throw new BridgeError(401,'unauthenticated');}
export function conflict():never{throw new BridgeError(409,'changed');}

export type Role='applicant'|'staff';
export type PublicKey={kty:'EC';crv:'P-256';x:string;y:string};
export type Registration=BridgeScope & {
  role:Role; redirectUri:string; webhook?:string; clientKey:PublicKey; issuerKey:PublicKey;
  permissions:string[];
};
export type Delegation={
  grantId:string; principalId:string; registration:Registration; permissions:string[];
};

const actions={
  applicant:['advance','submit','resubmit','continue','decline','acknowledge','results'],
  staff:['start_review','request_correction','handover','approve','approve_release','reject','close']
};
export function permissions(role:Role,names:string[]){
  const allowed=['read','events','messages','message',...actions[role]];
  if(!Array.isArray(names)||!names.includes('read')||!names.every(n=>allowed.includes(n))||
    new Set(names).size!==names.length||names.includes('message')&&!names.includes('messages')||
    names.includes('acknowledge')&&!names.includes('results'))invalid();
}
export const allows=(d:Delegation,p:string)=>d.permissions.includes(p)&&d.registration.permissions.includes(p);
export function https(value:string){
  let url:URL;
  try{url=new URL(value);}catch{return invalid();}
  if(url.protocol!=='https:'||url.href!==value||url.username||url.password||value.includes('#'))invalid();
  return url;
}
// OIDC root issuers may omit the final slash. Preserve the exact issuer claim.
export function issuerUrl(value:string){
  if(!label(value)||value.includes('?'))invalid();
  const url=https(/^https:\/\/[^/]+$/.test(value)?value+'/':value);
  return url;
}
export async function one<T extends Record<string,unknown>>(db:Query,sql:string,params:unknown[]){
  return (await db.query<T>(sql,params)).rows[0];
}

// The same reviewed profile can be served by different runtimes. Object key order is immaterial.
export function canonical(value:unknown):string{
  if(Array.isArray(value))return '['+value.map(canonical).join(',')+']';
  if(object(value))return '{'+Object.keys(value).sort().map(k=>JSON.stringify(k)+':'+canonical(value[k])).join(',')+'}';
  return JSON.stringify(value);
}
