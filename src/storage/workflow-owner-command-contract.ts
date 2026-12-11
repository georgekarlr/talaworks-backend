import {storageId} from './user-storage-repository-scope.ts';
export type OwnerOperation='ownerVersions'|'ownerDestinations'|'ownerIncomingRoutes'|'ownerPublish'|'ownerAcceptRoute';
export const OWNER_OPERATIONS=['ownerVersions','ownerDestinations','ownerIncomingRoutes','ownerPublish','ownerAcceptRoute'] as const;
export const isOwnerOperation=(x:string):x is OwnerOperation=>(OWNER_OPERATIONS as readonly string[]).includes(x);
const fail=():never=>{throw Error('WORKFLOW_OWNER_UNAVAILABLE');};
const integer=(x:unknown,max=2147483647):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=1&&x<=max;
function exact(raw:unknown,keys:string){if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();return raw as Record<string,unknown>;}
const object=(x:unknown)=>x!==null&&typeof x==='object'&&!Array.isArray(x);
export function parseOwnerCommand(op:OwnerOperation,raw:unknown){
 const keys=op==='ownerPublish'?'conditions,confirm,definition,destinationId,groupId,groupRevision,guidance,organizationId,requestKey':op==='ownerAcceptRoute'?'confirm,groupId,groupRevision,organizationId,routeId,sourceGroupId,sourceStepId,sourceVersion':op==='ownerIncomingRoutes'?'after,groupId,limit,organizationId,sourceGroupId,sourceVersion':'after,groupId,limit,organizationId';
 const q=exact(raw,keys);
 if(!storageId(q.organizationId)||!storageId(q.groupId))return fail();
 if(op==='ownerPublish'){
  if(!integer(q.groupRevision,2147483646)||q.confirm!==true||!storageId(q.requestKey)||!object(q.definition)||!(q.guidance===null||object(q.guidance))||!(q.conditions===null||object(q.conditions))||!(q.destinationId===null||storageId(q.destinationId))||new TextEncoder().encode(JSON.stringify(q)).byteLength>12288)return fail();
 }else if(op==='ownerAcceptRoute'){
  if(q.confirm!==true||!integer(q.groupRevision,2147483646)||!storageId(q.sourceGroupId)||!storageId(q.sourceStepId)||!storageId(q.routeId)||!integer(q.sourceVersion))return fail();
 }else{
  if(!integer(q.limit,10)||!(q.after===null||(op==='ownerVersions'?integer(q.after):storageId(q.after))))return fail();
  if(op==='ownerIncomingRoutes'&&(!storageId(q.sourceGroupId)||!integer(q.sourceVersion)))return fail();
 }
 return Object.freeze({...q});
}
export function parseOwnerResult(op:OwnerOperation,raw:unknown,q:ReturnType<typeof parseOwnerCommand>){
 if(op==='ownerPublish'){
  const v=exact(raw,'groupId,intakeOpened,organizationId,published,revision,version');
  if(v.organizationId!==q.organizationId||v.groupId!==q.groupId||!integer(v.version)||v.published!==true||v.intakeOpened!==false||typeof q.groupRevision!=='number'||v.revision!==q.groupRevision+1)return fail();
  return Object.freeze({...v});
 }
 if(op==='ownerAcceptRoute'){
  const v=exact(raw,'accepted,routeId,targetGroupId');
  if(v.routeId!==q.routeId||v.targetGroupId!==q.groupId||v.accepted!==true)return fail();
  return Object.freeze({...v});
 }
 const p=exact(raw,'groupId,groupRevision,items,nextAfter,organizationId');
 if(p.organizationId!==q.organizationId||p.groupId!==q.groupId||!integer(p.groupRevision)||!Array.isArray(p.items)||typeof q.limit!=='number'||p.items.length>q.limit)return fail();
 let last=q.after;
 const items=p.items.map(raw=>{
  let id:unknown,v:Record<string,unknown>;
  if(op==='ownerVersions'){
   v=exact(raw,'advanced,configured,destinationId,entryStepId,title,version');id=v.version;
   if(!integer(id)||typeof v.title!=='string'||v.title.length<1||Array.from(v.title).length>80||!storageId(v.entryStepId)||!(v.destinationId===null||storageId(v.destinationId))||typeof v.advanced!=='boolean'||typeof v.configured!=='boolean')return fail();
  }else if(op==='ownerDestinations'){
   v=exact(raw,'bindingReady,destinationId,mode');id=v.destinationId;
   if(!storageId(id)||!['talaworks_managed','byos'].includes(String(v.mode))||typeof v.bindingReady!=='boolean')return fail();
  }else{
   v=exact(raw,'accepted,routeId,sourceStepId,targetStepId,targetVersion');id=v.routeId;
   if(!storageId(id)||!storageId(v.sourceStepId)||!storageId(v.targetStepId)||!integer(v.targetVersion)||typeof v.accepted!=='boolean')return fail();
  }
  if(last!==null&&((typeof id==='number'&&typeof last==='number'&&id<=last)||(typeof id==='string'&&typeof last==='string'&&id<=last)))return fail();
  last=id;return Object.freeze({...v});
 });
 if(p.nextAfter!==null&&(p.nextAfter!==last||items.length!==q.limit))return fail();
 return Object.freeze({...p,items:Object.freeze(items)});
}
