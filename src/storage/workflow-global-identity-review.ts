// Inactive identity allocation reference ledger. No database or authority.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
const fail=():never=>{throw Error('GLOBAL_IDENTITY_REVIEW_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
const owners:Readonly<Record<string,readonly string[]>>=Object.freeze({
 namespace:[],object:[],'credential-root':[],barrier:[],'journal-commit':[],
 'account-token':['credential-root'],'bucket-token':['account-token'],'part-token':['account-token'],
 'writer-operation':['account-token','bucket-token','part-token'],fence:['object'],
 'attempt-commit':['account-token','bucket-token','part-token','writer-operation'],
 receipt:['attempt-commit'],handoff:['attempt-commit'],'provider-outcome':['handoff']
});
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const keys=fields.split(',');if(Object.keys(raw).length!==keys.length||keys.some(k=>!Object.hasOwn(raw,k)))return fail();
 return raw as Readonly<Record<string,unknown>>;
}
type Claim=Readonly<{ordinal:number;id:string;kind:string;namespaceDigest:string;ownerId:string|null;bindingDigest:string}>;
// One allocation per UUID across every supplied namespace and domain. A
// committed attempt and its same-ID receipt refer to its existing allocation,
// not new allocations. Actual allocation, evidence and alias resolution are external.
export function reviewGlobalIdentityRegistry(streamId:unknown,raw:unknown){
 if(!id(streamId))return fail();
 const entries=snapshotChronologyData(raw);
 if(!Array.isArray(entries)||entries.length>4096)return fail();
 const claims=new Map<string,Claim>(),namespaces=new Map<string,number>();
 const physical=new Set<string>(),handoffOwners=new Set<string>();
 const heads=[sha(['global-identity-genesis-v1',streamId])];
 for(let i=0;i<entries.length;i++){
  const e=exact(entries[i],'ordinal,id,kind,namespaceDigest,ownerId,bindingDigest');
  if(e.ordinal!==i+1||!id(e.id)||claims.has(e.id)||typeof e.kind!=='string'||!Object.hasOwn(owners,e.kind)||!hash(e.namespaceDigest)||!hash(e.bindingDigest))return fail();
  if(e.kind==='namespace'){
   if(namespaces.has(e.namespaceDigest)||e.bindingDigest!==e.namespaceDigest)return fail();namespaces.set(e.namespaceDigest,i+1);
  }else if(!namespaces.has(e.namespaceDigest))return fail();
  const allowed=owners[e.kind];
  if(allowed.length){
   if(!id(e.ownerId))return fail();const owner=claims.get(e.ownerId);
   if(!owner||owner.namespaceDigest!==e.namespaceDigest||!allowed.includes(owner.kind))return fail();
  }else if(e.ownerId!==null)return fail();
  if(e.kind==='object'){
   // bindingDigest must be the trusted canonical physical-object digest.
   if(physical.has(e.bindingDigest))return fail();physical.add(e.bindingDigest);
  }
  if(e.kind==='handoff'){
   if(!id(e.ownerId)||handoffOwners.has(e.ownerId))return fail();handoffOwners.add(e.ownerId);
  }
  const claim=Object.freeze({ordinal:i+1,id:e.id,kind:e.kind,namespaceDigest:e.namespaceDigest,ownerId:e.ownerId as string|null,bindingDigest:e.bindingDigest});
  claims.set(claim.id,claim);heads.push(sha(['global-identity-claim-v1',heads[i],claim.ordinal,claim.id,claim.kind,claim.namespaceDigest,claim.ownerId,claim.bindingDigest]));
 }
 return Object.freeze({status:'identity-references-only' as const,execution:'disabled' as const,count:entries.length,headDigest:heads[heads.length-1],prefixHeads:Object.freeze(heads),
  namespaces:Object.freeze([...namespaces].map(([namespaceDigest,ordinal])=>Object.freeze({namespaceDigest,ordinal}))),claims:Object.freeze([...claims.values()])});
}
