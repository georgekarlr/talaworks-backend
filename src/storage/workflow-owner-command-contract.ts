import {OWNER_PUBLICATION_BYTES,OWNER_DETAIL_BYTES} from './workflow-owner-limits.ts';
import {storageId} from './user-storage-repository-scope.ts';
export type OwnerOperation='ownerVersions'|'ownerDestinations'|'ownerIncomingRoutes'|'ownerPublish'|'ownerAcceptRoute'|'ownerVersionDetail'|'ownerRouteTargets'|'ownerAllIncomingRoutes';
export const OWNER_OPERATIONS=['ownerVersions','ownerDestinations','ownerIncomingRoutes','ownerPublish','ownerAcceptRoute','ownerVersionDetail','ownerRouteTargets','ownerAllIncomingRoutes'] as const;
export const isOwnerOperation=(x:string):x is OwnerOperation=>(OWNER_OPERATIONS as readonly string[]).includes(x);
const fail=():never=>{throw Error('WORKFLOW_OWNER_UNAVAILABLE');};
const integer=(x:unknown,max=2147483647):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=1&&x<=max;
function exact(raw:unknown,keys:string){if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();return raw as Record<string,unknown>;}
const object=(x:unknown)=>x!==null&&typeof x==='object'&&!Array.isArray(x);
export function parseOwnerCommand(op:OwnerOperation,raw:unknown){
 if(isDiscovery(op))return parseOwnerDiscoveryCommand(op,raw);
 const keys=op==='ownerPublish'?'conditions,confirm,definition,destinationId,groupId,groupRevision,guidance,organizationId,requestKey':op==='ownerAcceptRoute'?'confirm,groupId,groupRevision,organizationId,routeId,sourceGroupId,sourceStepId,sourceVersion':op==='ownerIncomingRoutes'?'after,groupId,limit,organizationId,sourceGroupId,sourceVersion':'after,groupId,limit,organizationId';
 const q=exact(raw,keys);
 if(!storageId(q.organizationId)||!storageId(q.groupId))return fail();
 if(op==='ownerPublish'){
  if(!integer(q.groupRevision,2147483646)||q.confirm!==true||!storageId(q.requestKey)||!object(q.definition)||!(q.guidance===null||object(q.guidance))||!(q.conditions===null||object(q.conditions))||!(q.destinationId===null||storageId(q.destinationId))||new TextEncoder().encode(JSON.stringify(q)).byteLength>OWNER_PUBLICATION_BYTES)return fail();
 }else if(op==='ownerAcceptRoute'){
  if(q.confirm!==true||!integer(q.groupRevision,2147483646)||!storageId(q.sourceGroupId)||!storageId(q.sourceStepId)||!storageId(q.routeId)||!integer(q.sourceVersion))return fail();
 }else{
  if(!integer(q.limit,10)||!(q.after===null||(op==='ownerVersions'?integer(q.after):storageId(q.after))))return fail();
  if(op==='ownerIncomingRoutes'&&(!storageId(q.sourceGroupId)||!integer(q.sourceVersion)))return fail();
 }
 return Object.freeze({...q});
}
export function parseOwnerResult(op:OwnerOperation,raw:unknown,q:ReturnType<typeof parseOwnerCommand>){
 if(isDiscovery(op))return parseOwnerDiscoveryResult(op,raw,q);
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

type DiscoveryOperation='ownerVersionDetail'|'ownerRouteTargets'|'ownerAllIncomingRoutes';
function isDiscovery(op:OwnerOperation):op is DiscoveryOperation{return op==='ownerVersionDetail'||op==='ownerRouteTargets'||op==='ownerAllIncomingRoutes';}
function cursor(op:DiscoveryOperation,raw:unknown){
 if(raw===null)return null;
 const c=exact(raw,op==='ownerRouteTargets'?'groupId,version':'groupId,routeId,stepId,version');
 if(!storageId(c.groupId)||!integer(c.version)||op==='ownerAllIncomingRoutes'&&(!storageId(c.stepId)||!storageId(c.routeId)))return fail();
 return c;
}
function tuple(op:DiscoveryOperation,c:Record<string,unknown>){return [c.groupId,c.version,...(op==='ownerAllIncomingRoutes'?[c.stepId,c.routeId]:[])];}
function ordered(op:DiscoveryOperation,a:Record<string,unknown>,b:Record<string,unknown>){
 const x=tuple(op,a),y=tuple(op,b);
 for(let i=0;i<x.length;i++){if(x[i]===y[i])continue;return typeof x[i]==='number'&&typeof y[i]==='number'?Number(x[i])<Number(y[i]):String(x[i])<String(y[i]);}return false;
}
function parseOwnerDiscoveryCommand(op:DiscoveryOperation,raw:unknown){
 const q=exact(raw,op==='ownerVersionDetail'?'groupId,organizationId,version':'after,groupId,limit,organizationId');
 if(!storageId(q.organizationId)||!storageId(q.groupId))return fail();
 if(op==='ownerVersionDetail'){if(!integer(q.version))return fail();}
 else{if(!integer(q.limit,10))return fail();cursor(op,q.after);}
 return Object.freeze({...q});
}
function parseOwnerDiscoveryResult(op:DiscoveryOperation,raw:unknown,q:Record<string,unknown>){
 if(op==='ownerVersionDetail'){
  const v=exact(raw,'conditions,configured,definition,destinationId,groupId,groupRevision,guidance,organizationId,version');
  if(v.organizationId!==q.organizationId||v.groupId!==q.groupId||v.version!==q.version||!integer(v.groupRevision)||typeof v.configured!=='boolean'||!object(v.definition)||
   !(v.guidance===null||object(v.guidance))||!(v.conditions===null||object(v.conditions))||!(v.destinationId===null||storageId(v.destinationId))||
   new TextEncoder().encode(JSON.stringify(v)).byteLength>OWNER_DETAIL_BYTES)return fail();
  return Object.freeze({...v});
 }
 const p=exact(raw,'groupId,groupRevision,items,nextAfter,organizationId');
 if(p.organizationId!==q.organizationId||p.groupId!==q.groupId||!integer(p.groupRevision)||!Array.isArray(p.items)||typeof q.limit!=='number'||p.items.length>q.limit)return fail();
 let last=cursor(op,q.after);
 const items=p.items.map(raw=>{
  let v:Record<string,unknown>,next:Record<string,unknown>;
  if(op==='ownerRouteTargets'){
   v=exact(raw,'configured,entryStepId,groupId,groupName,groupStatus,title,version');
   if(!storageId(v.groupId)||v.groupId===q.groupId||!integer(v.version)||!storageId(v.entryStepId)||typeof v.title!=='string'||Array.from(v.title).length>80||
    typeof v.groupName!=='string'||Array.from(v.groupName).length>200||!['paused','active'].includes(String(v.groupStatus))||typeof v.configured!=='boolean')return fail();
   next={groupId:v.groupId,version:v.version};
  }else{
   v=exact(raw,'accepted,routeId,sourceGroupId,sourceStepId,sourceVersion,targetStepId,targetVersion');
   if(!storageId(v.sourceGroupId)||v.sourceGroupId===q.groupId||!storageId(v.sourceStepId)||!storageId(v.routeId)||!storageId(v.targetStepId)||!integer(v.sourceVersion)||!integer(v.targetVersion)||typeof v.accepted!=='boolean')return fail();
   next={groupId:v.sourceGroupId,version:v.sourceVersion,stepId:v.sourceStepId,routeId:v.routeId};
  }
  if(last&&!ordered(op,last,next))return fail();last=next;return Object.freeze({...v});
 });
 const end=cursor(op,p.nextAfter);
 if(end!==null&&(!last||items.length!==q.limit||tuple(op,end).some((x,i)=>x!==tuple(op,last!)[i])))return fail();
 return Object.freeze({...p,items:Object.freeze(items)});
}
