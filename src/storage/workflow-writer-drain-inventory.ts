// Private review-only inventory contract. No authority, transport, or signer.
import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_INVENTORY_UNVERIFIED');};
const digest=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export type WriterInventoryScope=Readonly<{
 jobId:string;attemptId:string;organizationId:string;reservationId:string;objectId:string;destinationId:string;
 bindingMode:'talaworks_managed'|'byos';bindingFingerprint:string;transferKind:'single'|'multipart';
 lastOperationId:string;lastIntentDigest:string;
}>;
const identityKeys=['jobId','attemptId','organizationId','reservationId','objectId','destinationId'] as const;
export function parseWorkflowWriterDrainInventory(raw:unknown,scope:WriterInventoryScope){
 const p=exact(raw,'attemptId,bindingFingerprint,bindingMode,destinationId,externalWriters,jobId,objectId,operations,organizationId,physicalDrain,reservationId,transferKind');
 if(!scope||identityKeys.some(k=>!storageId(p[k])||p[k]!==scope[k])||
  !storageId(scope.lastOperationId)||!digest(scope.lastIntentDigest)||
  !digest(p.bindingFingerprint)||p.bindingFingerprint!==scope.bindingFingerprint||
  (p.bindingMode!=='talaworks_managed'&&p.bindingMode!=='byos')||p.bindingMode!==scope.bindingMode||
  (p.transferKind!=='single'&&p.transferKind!=='multipart')||p.transferKind!==scope.transferKind||
  p.physicalDrain!=='unverified'||p.externalWriters!=='unverified'||
  !Array.isArray(p.operations)||p.operations.length<1||p.operations.length>4||
  p.transferKind==='single'&&p.operations.length!==1)return fail();
 const seen=new Set<string>();
 const operations=Object.freeze(Array.from(p.operations,(raw,i)=>{
  const x=exact(raw,'action,intentDigest,ledgerAcknowledged,operationId,sequence');
  const action=p.transferKind==='single'?'put':i===0?'start':i===3?'finish':'part';
  if(!storageId(x.operationId)||seen.has(x.operationId)||!digest(x.intentDigest)||x.sequence!==i+1||
   x.action!==action||typeof x.ledgerAcknowledged!=='boolean')return fail();
  seen.add(x.operationId);
  return Object.freeze({operationId:x.operationId,intentDigest:x.intentDigest,sequence:i+1,action,ledgerAcknowledged:x.ledgerAcknowledged});
 }));
 const last=operations[operations.length-1];
 if(last.operationId!==scope.lastOperationId||last.intentDigest!==scope.lastIntentDigest)return fail();
 // A ledger acknowledgment is not a physical writer completion record.
 // Never produce a positive drain or external-writer exclusion result here.
 return Object.freeze({jobId:scope.jobId,attemptId:scope.attemptId,organizationId:scope.organizationId,reservationId:scope.reservationId,
  objectId:scope.objectId,destinationId:scope.destinationId,bindingMode:p.bindingMode,bindingFingerprint:p.bindingFingerprint,transferKind:p.transferKind,
  operations,physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
}
