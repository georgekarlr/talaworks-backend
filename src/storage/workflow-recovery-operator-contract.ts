// Inactive owner-only recovery operator discovery; no provider coordinates.
import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_RECOVERY_OPERATORS_UNAVAILABLE');};
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export function parseRecoveryOperatorPageInput(raw:unknown){
 const q=exact(raw,'after,attemptId,limit,operationId,organizationId');
 if(!storageId(q.organizationId)||!storageId(q.attemptId)||!storageId(q.operationId)||!(q.after===null||storageId(q.after))||
 typeof q.limit!=='number'||!Number.isSafeInteger(q.limit)||q.limit<1||q.limit>10)return fail();
 return Object.freeze({organizationId:q.organizationId,attemptId:q.attemptId,operationId:q.operationId,after:q.after,limit:q.limit});
}
export function parseRecoveryOperatorPage(raw:unknown,q:ReturnType<typeof parseRecoveryOperatorPageInput>,ownerId:string){
 const p=exact(raw,'attemptId,items,nextAfter,operationId,organizationId');
 if(!storageId(ownerId)||p.organizationId!==q.organizationId||p.attemptId!==q.attemptId||p.operationId!==q.operationId||!Array.isArray(p.items)||p.items.length>q.limit)return fail();
 let last=q.after;
 const items=Object.freeze(p.items.map(raw=>{
  const x=exact(raw,'principalId,role');
  if(!storageId(x.principalId)||x.principalId===ownerId||last!==null&&x.principalId<=last||(x.role!=='Owner'&&x.role!=='Manager'))return fail();
  last=x.principalId;return Object.freeze({principalId:x.principalId,role:x.role});
 }));
 if(p.nextAfter!==null&&(!storageId(p.nextAfter)||p.nextAfter!==last||items.length!==q.limit))return fail();
 return Object.freeze({organizationId:q.organizationId,attemptId:q.attemptId,operationId:q.operationId,items,nextAfter:p.nextAfter as string|null});
}
